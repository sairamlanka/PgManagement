import { BadRequestException, Injectable } from '@nestjs/common';
import { AuthTokenPurpose, Prisma } from '@prisma/client';
import { randomToken, sha256 } from '../common/crypto.util';
import { PrismaService } from '../prisma/prisma.service';

export const TOKEN_TTL_MS: Record<AuthTokenPurpose, number> = {
  INVITE: 72 * 60 * 60 * 1000,
  RESET: 30 * 60 * 1000,
  VERIFY_EMAIL: 24 * 60 * 60 * 1000,
};

/** Single-use, expiring tokens for invites, resets and email verification. Only hashes are stored. */
@Injectable()
export class AuthTokensService {
  constructor(private readonly prisma: PrismaService) {}

  async issue(userId: string, purpose: AuthTokenPurpose, tx: Prisma.TransactionClient = this.prisma): Promise<string> {
    // A new token invalidates any older unused token for the same purpose.
    await tx.authToken.updateMany({ where: { userId, purpose, usedAt: null }, data: { usedAt: new Date() } });
    const token = randomToken();
    await tx.authToken.create({
      data: { userId, purpose, tokenHash: sha256(token), expiresAt: new Date(Date.now() + TOKEN_TTL_MS[purpose]) },
    });
    return token;
  }

  /** Looks a token up without using it (e.g. to show the invite screen). */
  async peek(token: string, purpose: AuthTokenPurpose) {
    const row = await this.prisma.authToken.findUnique({ where: { tokenHash: sha256(token) }, include: { user: true } });
    if (!row || row.purpose !== purpose || row.usedAt || row.expiresAt < new Date()) {
      throw new BadRequestException({ code: 'TOKEN_INVALID', message: 'This link is invalid or has expired' });
    }
    return row;
  }

  /** Atomically marks the token used; fails if it was already used, expired or is for another purpose. */
  async consume(token: string, purpose: AuthTokenPurpose, tx: Prisma.TransactionClient) {
    const tokenHash = sha256(token);
    const res = await tx.authToken.updateMany({
      where: { tokenHash, purpose, usedAt: null, expiresAt: { gt: new Date() } },
      data: { usedAt: new Date() },
    });
    if (res.count !== 1) {
      throw new BadRequestException({ code: 'TOKEN_INVALID', message: 'This link is invalid or has expired' });
    }
    return tx.authToken.findUniqueOrThrow({ where: { tokenHash } });
  }
}
