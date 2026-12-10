import { BadRequestException, ConflictException, Inject, Injectable, NotFoundException } from '@nestjs/common';
import { BedStatus, Prisma, Role, UserStatus } from '@prisma/client';
import { randomInt } from 'crypto';
import { AuditService } from '../audit/audit.service';
import { AuthTokensService } from '../auth/auth-tokens.service';
import { maskId } from '../common/crypto.util';
import { APP_CONFIG, AppConfig } from '../config/config';
import { currentPeriod, nextPeriod } from '../common/period';
import { InvoicesService } from '../invoices/invoices.service';
import { MailService } from '../mail/mail.service';
import { PrismaService } from '../prisma/prisma.service';
import { PropertiesService } from '../properties/properties.service';
import { MAX_ID_FILE_BYTES, sniffMime } from '../storage/file-type';
import { NotificationsService } from '../notifications/notifications.service';
import { shortDate } from '../common/money';
import { StorageService } from '../storage/storage.service';
import { CheckoutDto, CreateTenantDto, MoveTenantDto, TenantQueryDto, UpdateTenantDto } from './dto/tenants.dto';

const notFound = () => new NotFoundException({ code: 'NOT_FOUND', message: 'Not found' });
export const ID_RETENTION_DAYS = 90;
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/** Short public tenant ID for "pay for others", e.g. T7K2Q9XM. No ambiguous characters. */
export function newTenantCode(): string {
  let s = 'T';
  for (let i = 0; i < 7; i++) s += CODE_ALPHABET[randomInt(CODE_ALPHABET.length)];
  return s;
}

function toDate(d: string) {
  return new Date(`${d}T00:00:00.000Z`);
}

@Injectable()
export class TenantsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly properties: PropertiesService,
    private readonly tokens: AuthTokensService,
    private readonly mail: MailService,
    private readonly audit: AuditService,
    private readonly storage: StorageService,
    private readonly invoices: InvoicesService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
      private readonly notifications: NotificationsService,
  ) {}

  /**
   * Registers a tenant: one transaction locks the bed, checks it is free, creates the user (INVITED),
   * tenant and tenancy, marks the bed OCCUPIED and issues the invite token. The email goes out after commit.
   */
  async create(ownerId: string, dto: CreateTenantDto) {
    const existing = await this.prisma.user.findFirst({ where: { OR: [{ email: dto.email }, { phone: dto.phone }] } });
    if (existing) {
      throw new ConflictException({
        code: 'TENANT_EXISTS',
        message: existing.email === dto.email ? 'An account with this email already exists' : 'An account with this mobile number already exists',
      });
    }

    const result = await this.prisma.$transaction(async (tx) => {
      const bed = await this.properties.lockOwnedBed(tx, ownerId, dto.bedId);
      if (bed.status !== BedStatus.AVAILABLE && bed.status !== BedStatus.RESERVED) {
        throw new ConflictException({ code: 'BED_NOT_AVAILABLE', message: 'This bed is not available' });
      }
      const bedInfo = await tx.bed.findUniqueOrThrow({ where: { id: dto.bedId }, include: { room: { include: { property: true } } } });
      const rent = dto.monthlyRentPaise !== undefined ? BigInt(dto.monthlyRentPaise) : bedInfo.rentOverride ?? bedInfo.room.defaultRent;

      const user = await tx.user.create({
        data: { email: dto.email, phone: dto.phone, fullName: dto.fullName, role: Role.TENANT, status: UserStatus.INVITED },
      });
      const tenant = await this.createTenantRow(tx, {
        userId: user.id,
        ownerId,
        idType: dto.idType ?? (dto.idLast4 ? 'AADHAAR' : undefined),
        idLast4: dto.idLast4,
      });
      const tenancy = await tx.tenancy.create({
        data: { tenantId: tenant.id, bedId: dto.bedId, monthlyRent: rent, joiningDate: toDate(dto.joiningDate) },
      });
      await tx.bed.update({ where: { id: dto.bedId }, data: { status: BedStatus.OCCUPIED } });
      const token = await this.tokens.issue(user.id, 'INVITE', tx);
      await this.audit.log(
        { actorUserId: ownerId, action: 'tenant.create', entityType: 'tenant', entityId: tenant.id, metadata: { bedId: dto.bedId, tenancyId: tenancy.id } },
        tx,
      );
      await this.audit.log({ actorUserId: ownerId, action: 'bed.allocate', entityType: 'bed', entityId: dto.bedId, metadata: { tenantId: tenant.id } }, tx);
      return { tenant, token, propertyName: bedInfo.room.property.name };
    });

    await this.sendInvite(dto.email, dto.fullName, result.propertyName, result.token);
    // Raise invoices from the joining month up to this month straight away (backdated joins get each month).
    const now = currentPeriod();
    for (let p = dto.joiningDate.slice(0, 7); p <= now; p = nextPeriod(p)) {
      await this.invoices.generateForPeriod(p, ownerId);
    }
    return this.detail(ownerId, result.tenant.id);
  }

  private async createTenantRow(tx: Prisma.TransactionClient, data: Omit<Prisma.TenantUncheckedCreateInput, 'tenantCode'>) {
    for (let attempt = 0; attempt < 5; attempt++) {
      const code = newTenantCode();
      const clash = await tx.tenant.findUnique({ where: { tenantCode: code }, select: { id: true } });
      if (!clash) return tx.tenant.create({ data: { ...data, tenantCode: code } });
    }
    throw new Error('Could not allocate tenant code');
  }

  async list(ownerId: string, q: TenantQueryDto) {
    const where: Prisma.TenantWhereInput = { ownerId };
    const and: Prisma.TenantWhereInput[] = [];
    if (q.q) {
      const digits = q.q.replace(/\D/g, '');
      and.push({
        OR: [
          { user: { fullName: { contains: q.q, mode: 'insensitive' } } },
          { tenantCode: { equals: q.q.toUpperCase() } },
          ...(digits.length >= 3 ? [{ user: { phone: { contains: digits } } }] : []),
          { tenancies: { some: { status: 'ACTIVE', bed: { room: { roomNumber: { equals: q.q, mode: 'insensitive' } } } } } },
        ],
      });
    }
    if (q.propertyId) and.push({ tenancies: { some: { status: 'ACTIVE', bed: { room: { propertyId: q.propertyId } } } } });
    switch (q.status) {
      case 'active':
        and.push({ user: { status: 'ACTIVE' } }, { tenancies: { some: { status: 'ACTIVE' } } });
        break;
      case 'invited':
        and.push({ user: { status: 'INVITED' } });
        break;
      case 'checked_out':
        and.push({ tenancies: { none: { status: 'ACTIVE' } } }, { user: { status: { not: 'DISABLED' } } });
        break;
      case 'deactivated':
        and.push({ user: { status: 'DISABLED' } });
        break;
    }
    if (and.length) where.AND = and;

    const tenants = await this.prisma.tenant.findMany({
      where,
      include: { user: true, tenancies: { where: { status: 'ACTIVE' }, include: this.bedPath } },
      orderBy: { user: { fullName: 'asc' } },
      take: 200,
    });
    return tenants.map((t) => this.summary(t));
  }

  private async userIdOf(tenantId: string) {
    return (await this.prisma.tenant.findUniqueOrThrow({ where: { id: tenantId }, select: { userId: true } })).userId;
  }

  async detail(ownerId: string, tenantId: string) {
    const t = await this.prisma.tenant.findFirst({
      where: { id: tenantId, ownerId },
      include: { user: true, tenancies: { orderBy: { createdAt: 'desc' }, include: this.bedPath } },
    });
    if (!t) throw notFound();
    const current = t.tenancies.find((x) => x.status === 'ACTIVE');
    return {
      ...this.summary({ ...t, tenancies: current ? [current] : [] }),
      email: t.user.email,
      idType: t.idType,
      idMasked: maskId(t.idLast4),
      idDocuments: { front: !!t.idFrontKey, back: !!t.idBackKey },
      consentAt: t.consentAt,
      history: t.tenancies.map((x) => ({
        tenancyId: x.id,
        status: x.status,
        propertyName: x.bed.room.property.name,
        roomNumber: x.bed.room.roomNumber,
        bedLabel: x.bed.label,
        monthlyRentPaise: x.monthlyRent,
        joiningDate: x.joiningDate,
        checkoutDate: x.checkoutDate,
      })),
    };
  }

  async update(ownerId: string, tenantId: string, dto: UpdateTenantDto) {
    const t = await this.ownedTenant(ownerId, tenantId);
    if (dto.email && dto.email !== t.user.email && t.user.status !== UserStatus.INVITED) {
      throw new BadRequestException({ code: 'EMAIL_LOCKED', message: 'Email can only be changed before the tenant activates their account' });
    }
    await this.prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id: t.userId }, data: { fullName: dto.fullName, phone: dto.phone, email: dto.email } });
      await tx.tenant.update({ where: { id: tenantId }, data: { idType: dto.idType, idLast4: dto.idLast4 } });
      await this.audit.log({ actorUserId: ownerId, action: 'tenant.update', entityType: 'tenant', entityId: tenantId, metadata: { fields: Object.keys(dto) } }, tx);
    });
    if (dto.email && dto.email !== t.user.email) await this.resendInvite(ownerId, tenantId);
    return this.detail(ownerId, tenantId);
  }

  async resendInvite(ownerId: string, tenantId: string) {
    const t = await this.ownedTenant(ownerId, tenantId);
    if (t.user.status !== UserStatus.INVITED) {
      throw new BadRequestException({ code: 'ALREADY_ACTIVE', message: 'This tenant has already activated their account' });
    }
    const token = await this.tokens.issue(t.userId, 'INVITE');
    const tenancy = await this.prisma.tenancy.findFirst({ where: { tenantId, status: 'ACTIVE' }, include: this.bedPath });
    await this.sendInvite(t.user.email, t.user.fullName, tenancy?.bed.room.property.name ?? 'your PG', token);
    await this.audit.log({ actorUserId: ownerId, action: 'tenant.invite_resent', entityType: 'tenant', entityId: tenantId });
  }

  /** Moves a tenant to another bed. Both beds are locked in id order so concurrent moves can't deadlock. */
  async move(ownerId: string, tenantId: string, dto: MoveTenantDto) {
    await this.ownedTenant(ownerId, tenantId);
    await this.prisma.$transaction(async (tx) => {
      const tenancy = await tx.tenancy.findFirst({ where: { tenantId, status: 'ACTIVE' } });
      if (!tenancy) throw new BadRequestException({ code: 'NOT_CHECKED_IN', message: 'This tenant has no current bed' });
      if (tenancy.bedId === dto.bedId) throw new BadRequestException({ code: 'SAME_BED', message: 'The tenant is already in this bed' });
      const [first, second] = [tenancy.bedId, dto.bedId].sort();
      const locked = [await this.properties.lockOwnedBed(tx, ownerId, first), await this.properties.lockOwnedBed(tx, ownerId, second)];
      const target = locked.find((b) => b.id === dto.bedId)!;
      if (target.status !== BedStatus.AVAILABLE && target.status !== BedStatus.RESERVED) {
        throw new ConflictException({ code: 'BED_NOT_AVAILABLE', message: 'This bed is not available' });
      }
      await tx.tenancy.update({
        where: { id: tenancy.id },
        data: { bedId: dto.bedId, monthlyRent: dto.monthlyRentPaise === undefined ? undefined : BigInt(dto.monthlyRentPaise) },
      });
      await tx.bed.update({ where: { id: tenancy.bedId }, data: { status: BedStatus.AVAILABLE } });
      await tx.bed.update({ where: { id: dto.bedId }, data: { status: BedStatus.OCCUPIED } });
      await this.audit.log(
        { actorUserId: ownerId, action: 'tenant.move', entityType: 'tenant', entityId: tenantId, metadata: { fromBed: tenancy.bedId, toBed: dto.bedId } },
        tx,
      );
    });
    const detail = await this.detail(ownerId, tenantId);
    const now = detail.history[0];
    await this.notifications.notify(await this.userIdOf(tenantId), {
      type: 'tenant.moved',
      title: 'Your bed has changed',
      body: `You've been moved to room ${now.roomNumber}, bed ${now.bedLabel} at ${now.propertyName}.`,
      data: { tenancyId: now.tenancyId },
    });
    return detail;
  }

  /** Ends the tenancy, frees the bed and schedules ID images for deletion. Dues and receipts stay visible. */
  async checkout(ownerId: string, tenantId: string, dto: CheckoutDto) {
    await this.ownedTenant(ownerId, tenantId);
    await this.prisma.$transaction(async (tx) => {
      const tenancy = await tx.tenancy.findFirst({ where: { tenantId, status: 'ACTIVE' } });
      if (!tenancy) throw new BadRequestException({ code: 'NOT_CHECKED_IN', message: 'This tenant is already checked out' });
      const checkoutDate = toDate(dto.checkoutDate);
      if (checkoutDate < tenancy.joiningDate) {
        throw new BadRequestException({ code: 'INVALID_DATE', message: 'Check-out date is before the joining date' });
      }
      await this.properties.lockOwnedBed(tx, ownerId, tenancy.bedId);
      await tx.tenancy.update({ where: { id: tenancy.id }, data: { status: 'ENDED', checkoutDate } });
      await tx.bed.update({ where: { id: tenancy.bedId }, data: { status: BedStatus.AVAILABLE } });
      await tx.tenant.update({
        where: { id: tenantId },
        data: { idDeleteAfter: new Date(checkoutDate.getTime() + ID_RETENTION_DAYS * 86_400_000) },
      });
      await this.audit.log(
        { actorUserId: ownerId, action: 'tenant.checkout', entityType: 'tenant', entityId: tenantId, metadata: { bedId: tenancy.bedId, checkoutDate: dto.checkoutDate } },
        tx,
      );
      await this.audit.log({ actorUserId: ownerId, action: 'bed.release', entityType: 'bed', entityId: tenancy.bedId, metadata: { tenantId } }, tx);
    });
    await this.notifications.notify(await this.userIdOf(tenantId), {
      type: 'tenant.checked_out',
      title: 'Check-out recorded',
      body: `Your PG owner recorded your check-out on ${shortDate(toDate(dto.checkoutDate))}. Any unpaid rent still shows in the app.`,
      email: true,
    });
    return this.detail(ownerId, tenantId);
  }

  /** Blocks sign-in and revokes sessions. A tenant still in a bed must be checked out first. */
  async deactivate(ownerId: string, tenantId: string) {
    const t = await this.ownedTenant(ownerId, tenantId);
    const active = await this.prisma.tenancy.count({ where: { tenantId, status: 'ACTIVE' } });
    if (active) throw new ConflictException({ code: 'STILL_CHECKED_IN', message: 'Check the tenant out before deactivating them' });
    await this.prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id: t.userId }, data: { status: UserStatus.DISABLED } });
      await tx.session.updateMany({ where: { userId: t.userId, revokedAt: null }, data: { revokedAt: new Date() } });
      await tx.authToken.updateMany({ where: { userId: t.userId, usedAt: null }, data: { usedAt: new Date() } });
      if (!t.idDeleteAfter) await tx.tenant.update({ where: { id: tenantId }, data: { idDeleteAfter: new Date(Date.now() + ID_RETENTION_DAYS * 86_400_000) } });
      await this.audit.log({ actorUserId: ownerId, action: 'tenant.deactivate', entityType: 'tenant', entityId: tenantId }, tx);
    });
    // A disabled account must not keep getting pushes on a phone it may no longer hold.
    await this.notifications.removeAllDevices(t.userId);
    return this.detail(ownerId, tenantId);
  }

  // ---------- ID documents ----------

  async uploadIdDocument(ownerId: string, tenantId: string, side: 'front' | 'back', file: Express.Multer.File | undefined) {
    const t = await this.ownedTenant(ownerId, tenantId);
    if (!file) throw new BadRequestException({ code: 'FILE_REQUIRED', message: 'Choose a photo or PDF to upload' });
    if (file.size > MAX_ID_FILE_BYTES) throw new BadRequestException({ code: 'FILE_TOO_LARGE', message: 'File must be 5 MB or smaller' });
    const mime = sniffMime(file.buffer);
    if (!mime) throw new BadRequestException({ code: 'FILE_TYPE', message: 'Only JPG, PNG or PDF files are allowed' });

    const { key } = await this.storage.put(file.buffer, mime);
    const oldKey = side === 'front' ? t.idFrontKey : t.idBackKey;
    await this.prisma.tenant.update({ where: { id: tenantId }, data: side === 'front' ? { idFrontKey: key } : { idBackKey: key } });
    if (oldKey) await this.storage.delete(oldKey);
    await this.audit.log({ actorUserId: ownerId, action: 'document.upload', entityType: 'tenant', entityId: tenantId, metadata: { side, mime, bytes: file.size } });
    return { side, uploaded: true };
  }

  /** Issues a 5-minute signed link to view one side of a tenant's ID. Owner-only, audited. */
  async idDocumentLink(ownerId: string, tenantId: string, side: 'front' | 'back') {
    const t = await this.ownedTenant(ownerId, tenantId);
    const key = side === 'front' ? t.idFrontKey : t.idBackKey;
    if (!key) throw notFound();
    const { token, expiresAt } = this.storage.signedToken(key, 300);
    await this.audit.log({ actorUserId: ownerId, action: 'document.view_link', entityType: 'tenant', entityId: tenantId, metadata: { side } });
    return { url: `${this.config.publicUrl}/api/v1/files/${token}`, expiresAt };
  }

  async deleteIdDocument(ownerId: string, tenantId: string, side: 'front' | 'back') {
    const t = await this.ownedTenant(ownerId, tenantId);
    const key = side === 'front' ? t.idFrontKey : t.idBackKey;
    if (!key) throw notFound();
    await this.prisma.tenant.update({ where: { id: tenantId }, data: side === 'front' ? { idFrontKey: null } : { idBackKey: null } });
    await this.storage.delete(key);
    await this.audit.log({ actorUserId: ownerId, action: 'document.delete', entityType: 'tenant', entityId: tenantId, metadata: { side } });
  }

  /** Retention job: deletes ID images whose retention period has passed. Returns how many tenants were purged. */
  async purgeExpiredIdDocuments(now = new Date()): Promise<number> {
    const due = await this.prisma.tenant.findMany({
      where: { idDeleteAfter: { lte: now }, OR: [{ idFrontKey: { not: null } }, { idBackKey: { not: null } }] },
      select: { id: true, idFrontKey: true, idBackKey: true },
    });
    for (const t of due) {
      for (const key of [t.idFrontKey, t.idBackKey]) if (key) await this.storage.delete(key);
      await this.prisma.tenant.update({ where: { id: t.id }, data: { idFrontKey: null, idBackKey: null } });
      await this.audit.log({ action: 'document.retention_purge', entityType: 'tenant', entityId: t.id });
    }
    return due.length;
  }

  // ---------- helpers ----------

  private readonly bedPath = { bed: { include: { room: { include: { property: { select: { id: true, name: true } } } } } } };

  private summary(t: {
    id: string;
    tenantCode: string;
    user: { fullName: string; phone: string; status: UserStatus };
    tenancies: { id: string; monthlyRent: bigint; joiningDate: Date; bed: { id: string; label: string; room: { roomNumber: string; property: { id: string; name: string } } } }[];
  }) {
    const c = t.tenancies[0];
    const accountStatus = t.user.status === 'DISABLED' ? 'DEACTIVATED' : t.user.status === 'INVITED' ? 'INVITED' : c ? 'ACTIVE' : 'CHECKED_OUT';
    return {
      id: t.id,
      tenantCode: t.tenantCode,
      fullName: t.user.fullName,
      phone: t.user.phone,
      accountStatus,
      current: c
        ? {
            tenancyId: c.id,
            propertyId: c.bed.room.property.id,
            propertyName: c.bed.room.property.name,
            roomNumber: c.bed.room.roomNumber,
            bedId: c.bed.id,
            bedLabel: c.bed.label,
            monthlyRentPaise: c.monthlyRent,
            joiningDate: c.joiningDate,
          }
        : null,
    };
  }

  private async ownedTenant(ownerId: string, tenantId: string) {
    const t = await this.prisma.tenant.findFirst({ where: { id: tenantId, ownerId }, include: { user: true } });
    if (!t) throw notFound();
    return t;
  }

  private async sendInvite(email: string, name: string, propertyName: string, token: string) {
    await this.mail.send(this.mail.inviteEmail(email, name, propertyName, `${this.config.appLinkBase}/activate?token=${token}`));
  }
}
