import { ForbiddenException, Inject, Injectable, UnauthorizedException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Role, User, UserStatus } from '@prisma/client';
import * as argon2 from 'argon2';
import { randomUUID } from 'crypto';
import { AuditService } from '../audit/audit.service';
import { randomToken, sha256 } from '../common/crypto.util';
import { APP_CONFIG, AppConfig } from '../config/config';
import { MailService } from '../mail/mail.service';
import { NotificationsService } from '../notifications/notifications.service';
import { PrismaService } from '../prisma/prisma.service';
import { AuthTokensService } from './auth-tokens.service';
import { normalisePhone, RegisterOwnerDto } from './dto/auth.dto';

export const MAX_FAILED_LOGINS = 5;
export const LOCKOUT_MS = 15 * 60 * 1000;
const ARGON_OPTS = { type: argon2.argon2id, memoryCost: 19456, timeCost: 2, parallelism: 1 } as const;

export interface RequestMeta {
  ip?: string;
  userAgent?: string;
}

export interface TokenPair {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
  role: Role;
}

@Injectable()
export class AuthService {
  private dummyHash?: Promise<string>;

  constructor(
    private readonly prisma: PrismaService,
    private readonly jwt: JwtService,
    private readonly tokens: AuthTokensService,
    private readonly mail: MailService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationsService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
  ) {}

  hashPassword(password: string): Promise<string> {
    return argon2.hash(password, { ...ARGON_OPTS });
  }

  async registerOwner(dto: RegisterOwnerDto, meta: RequestMeta) {
    const passwordHash = await this.hashPassword(dto.password);
    const { user, token } = await this.prisma.$transaction(async (tx) => {
      const user = await tx.user.create({
        data: {
          email: dto.email,
          phone: dto.phone,
          fullName: dto.fullName,
          passwordHash,
          role: Role.OWNER,
          status: UserStatus.ACTIVE,
          ownerProfile: { create: { businessName: dto.businessName } },
        },
      });
      const token = await this.tokens.issue(user.id, 'VERIFY_EMAIL', tx);
      await this.audit.log({ actorUserId: user.id, action: 'owner.register', entityType: 'user', entityId: user.id, ...meta }, tx);
      return { user, token };
    });
    await this.mail.send(this.mail.verifyEmail(user.email, `${this.config.appLinkBase}/verify-email?token=${token}`));
    return this.startSession(user, undefined);
  }

  async login(identifier: string, password: string, device: string | undefined, meta: RequestMeta): Promise<TokenPair> {
    const user = await this.findByIdentifier(identifier);
    const invalid = new UnauthorizedException({ code: 'INVALID_CREDENTIALS', message: 'Email/mobile or password is incorrect' });

    if (!user || !user.passwordHash) {
      // Spend the same time as a real check so response time doesn't reveal which accounts exist.
      this.dummyHash ??= this.hashPassword(randomToken());
      await argon2.verify(await this.dummyHash, password).catch(() => false);
      await this.audit.log({ action: 'auth.login_failed', metadata: { reason: 'unknown_or_inactive' }, ...meta });
      throw invalid;
    }
    if (user.lockedUntil && user.lockedUntil > new Date()) {
      await this.audit.log({ actorUserId: user.id, action: 'auth.login_blocked', metadata: { reason: 'locked' }, ...meta });
      throw new ForbiddenException({ code: 'ACCOUNT_LOCKED', message: 'Too many attempts. Try again in a few minutes or reset your password.' });
    }
    const ok = await argon2.verify(user.passwordHash, password);
    if (!ok) {
      const failed = user.failedLogins + 1;
      await this.prisma.user.update({
        where: { id: user.id },
        data: failed >= MAX_FAILED_LOGINS
          ? { failedLogins: 0, lockedUntil: new Date(Date.now() + LOCKOUT_MS) }
          : { failedLogins: failed },
      });
      await this.audit.log({ actorUserId: user.id, action: 'auth.login_failed', metadata: { reason: 'bad_password', failed }, ...meta });
      throw invalid;
    }
    if (user.status !== UserStatus.ACTIVE) {
      await this.audit.log({ actorUserId: user.id, action: 'auth.login_blocked', metadata: { reason: user.status }, ...meta });
      throw new ForbiddenException({ code: 'ACCOUNT_INACTIVE', message: 'This account is not active' });
    }
    if (user.failedLogins > 0 || user.lockedUntil) {
      await this.prisma.user.update({ where: { id: user.id }, data: { failedLogins: 0, lockedUntil: null } });
    }
    await this.audit.log({ actorUserId: user.id, action: 'auth.login', entityType: 'user', entityId: user.id, ...meta });
    return this.startSession(user, device);
  }

  /** Rotates the refresh token. Reusing an already-rotated token revokes the whole session family. */
  async refresh(refreshToken: string, meta: RequestMeta): Promise<TokenPair> {
    const session = await this.prisma.session.findUnique({ where: { refreshTokenHash: sha256(refreshToken) }, include: { user: true } });
    const invalid = new UnauthorizedException({ code: 'SESSION_INVALID', message: 'Please sign in again' });
    if (!session) throw invalid;
    if (session.revokedAt) {
      if (session.replacedById) {
        await this.prisma.session.updateMany({ where: { familyId: session.familyId, revokedAt: null }, data: { revokedAt: new Date() } });
        await this.audit.log({ actorUserId: session.userId, action: 'auth.refresh_reuse_detected', entityType: 'session', entityId: session.familyId, ...meta });
      }
      throw invalid;
    }
    if (session.expiresAt < new Date() || session.user.status !== UserStatus.ACTIVE) throw invalid;

    const next = this.newRefreshToken();
    const nextId = randomUUID();
    // Conditional update makes concurrent refreshes with the same token safe: only one wins.
    const claimed = await this.prisma.session.updateMany({
      where: { id: session.id, revokedAt: null },
      data: { revokedAt: new Date(), replacedById: nextId },
    });
    if (claimed.count !== 1) throw invalid;
    await this.prisma.session.create({
      data: {
        id: nextId,
        userId: session.userId,
        familyId: session.familyId,
        refreshTokenHash: sha256(next),
        device: session.device,
        expiresAt: session.expiresAt,
      },
    });
    return { ...this.signAccess(session.user, nextId), refreshToken: next };
  }

  async logout(sessionId: string, userId: string, meta: RequestMeta) {
    const s = await this.prisma.session.findUnique({ where: { id: sessionId } });
    if (s && s.userId === userId) {
      await this.prisma.session.updateMany({ where: { familyId: s.familyId, revokedAt: null }, data: { revokedAt: new Date() } });
    }
    await this.audit.log({ actorUserId: userId, action: 'auth.logout', ...meta });
  }

  /** Always resolves the same way so the endpoint can't be used to discover accounts. */
  async forgotPassword(identifier: string, meta: RequestMeta) {
    const user = await this.findByIdentifier(identifier);
    if (!user || user.status !== UserStatus.ACTIVE) return;
    const token = await this.tokens.issue(user.id, 'RESET');
    await this.mail.send(this.mail.resetEmail(user.email, `${this.config.appLinkBase}/reset-password?token=${token}`));
    await this.audit.log({ actorUserId: user.id, action: 'auth.reset_requested', ...meta });
  }

  async resetPassword(token: string, password: string, meta: RequestMeta) {
    const passwordHash = await this.hashPassword(password);
    await this.prisma.$transaction(async (tx) => {
      const row = await this.tokens.consume(token, 'RESET', tx);
      await tx.user.update({ where: { id: row.userId }, data: { passwordHash, failedLogins: 0, lockedUntil: null } });
      await tx.session.updateMany({ where: { userId: row.userId, revokedAt: null }, data: { revokedAt: new Date() } });
      await this.audit.log({ actorUserId: row.userId, action: 'auth.password_reset', entityType: 'user', entityId: row.userId, ...meta }, tx);
    });
  }

  async inviteDetails(token: string) {
    const row = await this.tokens.peek(token, 'INVITE');
    const tenancy = await this.prisma.tenancy.findFirst({
      where: { tenant: { userId: row.userId }, status: 'ACTIVE' },
      include: { bed: { include: { room: { include: { property: true } } } } },
    });
    return {
      fullName: row.user.fullName,
      email: row.user.email,
      propertyName: tenancy?.bed.room.property.name ?? null,
      expiresAt: row.expiresAt,
    };
  }

  /** Tenant sets a password from the invite link; the account becomes ACTIVE and consent is recorded. */
  async activate(token: string, password: string, device: string | undefined, meta: RequestMeta): Promise<TokenPair> {
    const passwordHash = await this.hashPassword(password);
    const user = await this.prisma.$transaction(async (tx) => {
      const row = await this.tokens.consume(token, 'INVITE', tx);
      const user = await tx.user.update({
        where: { id: row.userId },
        data: { passwordHash, status: UserStatus.ACTIVE, emailVerified: true },
      });
      await tx.tenant.updateMany({ where: { userId: user.id }, data: { consentAt: new Date() } });
      await this.audit.log({ actorUserId: user.id, action: 'tenant.activated', entityType: 'user', entityId: user.id, ...meta }, tx);
      return user;
    });
    const tenant = await this.prisma.tenant.findUnique({ where: { userId: user.id } });
    if (tenant) {
      await this.notifications.notify(tenant.ownerId, {
        type: 'tenant.activated',
        title: 'Tenant joined the app',
        body: `${user.fullName} has set up their account and can now pay rent in the app.`,
        data: { tenantId: tenant.id },
      });
    }
    return this.startSession(user, device);
  }

  async verifyEmail(token: string) {
    await this.prisma.$transaction(async (tx) => {
      const row = await this.tokens.consume(token, 'VERIFY_EMAIL', tx);
      await tx.user.update({ where: { id: row.userId }, data: { emailVerified: true } });
    });
  }

  async changePassword(userId: string, sessionId: string, current: string, next: string, meta: RequestMeta) {
    const user = await this.prisma.user.findUniqueOrThrow({ where: { id: userId } });
    if (!user.passwordHash || !(await argon2.verify(user.passwordHash, current))) {
      throw new UnauthorizedException({ code: 'INVALID_CREDENTIALS', message: 'Current password is incorrect' });
    }
    const passwordHash = await this.hashPassword(next);
    const keep = await this.prisma.session.findUnique({ where: { id: sessionId } });
    await this.prisma.$transaction([
      this.prisma.user.update({ where: { id: userId }, data: { passwordHash } }),
      // Sign out every other device.
      this.prisma.session.updateMany({
        where: { userId, revokedAt: null, NOT: { familyId: keep?.familyId ?? '00000000-0000-0000-0000-000000000000' } },
        data: { revokedAt: new Date() },
      }),
    ]);
    await this.audit.log({ actorUserId: userId, action: 'auth.password_changed', ...meta });
  }

  async me(userId: string) {
    const user = await this.prisma.user.findUniqueOrThrow({
      where: { id: userId },
      include: { ownerProfile: true, tenant: true },
    });
    return {
      id: user.id,
      fullName: user.fullName,
      email: user.email,
      phone: user.phone,
      role: user.role,
      emailVerified: user.emailVerified,
      businessName: user.ownerProfile?.businessName ?? null,
      tenantCode: user.tenant?.tenantCode ?? null,
    };
  }

  private async findByIdentifier(identifier: string): Promise<User | null> {
    const id = identifier.trim();
    if (id.includes('@')) return this.prisma.user.findUnique({ where: { email: id.toLowerCase() } });
    const phone = normalisePhone(id);
    return typeof phone === 'string' ? this.prisma.user.findUnique({ where: { phone } }) : null;
  }

  private async startSession(user: User, device: string | undefined): Promise<TokenPair> {
    const refreshToken = this.newRefreshToken();
    const session = await this.prisma.session.create({
      data: {
        userId: user.id,
        familyId: randomUUID(),
        refreshTokenHash: sha256(refreshToken),
        device: device?.slice(0, 120),
        expiresAt: new Date(Date.now() + this.config.refreshTokenTtlDays * 86_400_000),
      },
    });
    return { ...this.signAccess(user, session.id), refreshToken };
  }

  private signAccess(user: Pick<User, 'id' | 'role'>, sessionId: string) {
    const accessToken = this.jwt.sign(
      { sub: user.id, role: user.role, sid: sessionId, typ: 'access' },
      { expiresIn: this.config.accessTokenTtlSec },
    );
    return { accessToken, expiresIn: this.config.accessTokenTtlSec, role: user.role };
  }

  private newRefreshToken() {
    return randomToken(48);
  }
}
