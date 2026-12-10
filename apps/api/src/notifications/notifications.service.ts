import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { MailService } from '../mail/mail.service';
import { PrismaService } from '../prisma/prisma.service';
import { PushService } from './push.service';

export type NotificationType =
  | 'invoice.generated'
  | 'invoice.due_soon'
  | 'invoice.due_today'
  | 'invoice.overdue'
  | 'payment.awaiting_confirmation'
  | 'payment.confirmed'
  | 'payment.rejected'
  | 'payment.recorded'
  | 'payments.pending_reminder'
  | 'tenant.activated'
  | 'tenant.moved'
  | 'tenant.checked_out';

export interface NotifyInput {
  type: NotificationType;
  title: string;
  body: string;
  /** Ids the app uses to open the right screen. Never personal data. */
  data?: Record<string, string>;
  /** Also send an email. Use for money events; keep chatty updates to push and the inbox. */
  email?: boolean;
  /** Set for scheduled reminders so a re-run doesn't notify twice. */
  dedupeKey?: string;
}

/**
 * One place to tell a user something: an inbox row, a push to each of their devices and, optionally, an email.
 * Delivery problems are logged and swallowed, so a failed push can never undo a payment or an invoice.
 */
@Injectable()
export class NotificationsService {
  private readonly logger = new Logger('Notifications');

  constructor(private readonly prisma: PrismaService, private readonly push: PushService, private readonly mail: MailService) {}

  async notify(userIds: string | string[], input: NotifyInput): Promise<number> {
    const ids = [...new Set(Array.isArray(userIds) ? userIds : [userIds])];
    let delivered = 0;
    for (const userId of ids) {
      try {
        if (await this.notifyOne(userId, input)) delivered++;
      } catch (e) {
        this.logger.error(`Notify ${input.type} failed: ${(e as Error).name}: ${(e as Error).message}`);
      }
    }
    return delivered;
  }

  private async notifyOne(userId: string, input: NotifyInput): Promise<boolean> {
    try {
      await this.prisma.notification.create({
        data: { userId, type: input.type, title: input.title, body: input.body, data: input.data ?? {}, dedupeKey: input.dedupeKey },
      });
    } catch (e) {
      // Already sent this reminder.
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') return false;
      throw e;
    }
    const user = await this.prisma.user.findUnique({ where: { id: userId }, include: { deviceTokens: true } });
    if (!user || user.status === 'DISABLED') return true;

    const tokens = user.deviceTokens.map((d) => d.fcmToken);
    const { invalidTokens } = await this.push.send(tokens, {
      title: input.title,
      body: input.body,
      data: { type: input.type, ...(input.data ?? {}) },
    });
    if (invalidTokens.length) await this.prisma.deviceToken.deleteMany({ where: { fcmToken: { in: invalidTokens } } });

    if (input.email && user.status === 'ACTIVE') {
      await this.mail.send(this.mail.notificationEmail(user.email, input.type, input.title, input.body));
    }
    return true;
  }

  // ---- Inbox ----

  async list(userId: string, before?: string, limit = 30) {
    const rows = await this.prisma.notification.findMany({
      where: { userId, ...(before ? { createdAt: { lt: new Date(before) } } : {}) },
      orderBy: { createdAt: 'desc' },
      take: Math.min(Math.max(limit, 1), 100),
    });
    const unread = await this.prisma.notification.count({ where: { userId, readAt: null } });
    return {
      unread,
      items: rows.map((n) => ({ id: n.id, type: n.type, title: n.title, body: n.body, data: n.data, read: !!n.readAt, createdAt: n.createdAt })),
      nextBefore: rows.length ? rows[rows.length - 1].createdAt.toISOString() : null,
    };
  }

  async unreadCount(userId: string) {
    return { unread: await this.prisma.notification.count({ where: { userId, readAt: null } }) };
  }

  async markRead(userId: string, id: string) {
    const res = await this.prisma.notification.updateMany({ where: { id, userId, readAt: null }, data: { readAt: new Date() } });
    if (!res.count && !(await this.prisma.notification.count({ where: { id, userId } }))) {
      throw new NotFoundException({ code: 'NOT_FOUND', message: 'Notification not found' });
    }
  }

  async markAllRead(userId: string) {
    await this.prisma.notification.updateMany({ where: { userId, readAt: null }, data: { readAt: new Date() } });
  }

  // ---- Devices ----

  /** A token belongs to one user: signing in on a shared phone moves it to the new user. */
  async registerDevice(userId: string, fcmToken: string, platform: string) {
    await this.prisma.deviceToken.upsert({
      where: { fcmToken },
      create: { userId, fcmToken, platform },
      update: { userId, platform, lastSeenAt: new Date() },
    });
  }

  async removeDevice(userId: string, fcmToken: string) {
    await this.prisma.deviceToken.deleteMany({ where: { userId, fcmToken } });
  }

  /** Drop all of a user's devices, e.g. when they sign out everywhere or their account is disabled. */
  async removeAllDevices(userId: string) {
    await this.prisma.deviceToken.deleteMany({ where: { userId } });
  }
}
