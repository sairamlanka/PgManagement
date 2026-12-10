import { Injectable } from '@nestjs/common';
import { formatPaise, periodLabel, shortDate } from '../common/money';
import { todayIst } from '../common/period';
import { PrismaService } from '../prisma/prisma.service';
import { NotificationsService, NotificationType } from './notifications.service';

const DAY = 86_400_000;

interface Stage {
  key: string;
  type: NotificationType;
  /** Due dates this stage covers, as day offsets from today (inclusive). */
  from: number;
  to: number;
  title: (period: string) => string;
  body: (amount: string, due: Date) => string;
  email: boolean;
}

/** Ranges, not exact days, so a missed run still sends; the dedupe key stops repeats. */
const STAGES: Stage[] = [
  { key: 'D-3', type: 'invoice.due_soon', from: 1, to: 3, title: (p) => `Rent for ${periodLabel(p)} is due soon`, body: (a, d) => `${a} is due on ${shortDate(d)}.`, email: false },
  { key: 'D0', type: 'invoice.due_today', from: 0, to: 0, title: (p) => `Rent for ${periodLabel(p)} is due today`, body: (a) => `${a} is due today. Pay in the app to avoid a late reminder.`, email: true },
  { key: 'D+1', type: 'invoice.overdue', from: -6, to: -1, title: (p) => `Rent for ${periodLabel(p)} is overdue`, body: (a, d) => `${a} was due on ${shortDate(d)}. Please pay as soon as you can.`, email: true },
  { key: 'D+7', type: 'invoice.overdue', from: -30, to: -7, title: (p) => `Rent for ${periodLabel(p)} is a week overdue`, body: (a, d) => `${a} has been due since ${shortDate(d)}. Please pay or talk to your PG owner.`, email: true },
];

/** Daily rent reminders for tenants and a nudge for owners with payments waiting to be confirmed. */
@Injectable()
export class RemindersService {
  constructor(private readonly prisma: PrismaService, private readonly notifications: NotificationsService) {}

  async sendDueReminders(now = new Date()): Promise<number> {
    const today = todayIst(now);
    let sent = 0;
    for (const stage of STAGES) {
      const invoices = await this.prisma.invoice.findMany({
        where: {
          status: { in: ['UNPAID', 'PARTIAL'] },
          dueDate: { gte: new Date(today.getTime() + stage.from * DAY), lte: new Date(today.getTime() + stage.to * DAY) },
          tenant: { user: { status: 'ACTIVE' } },
          // Don't nag someone whose payment is already with the owner for confirmation.
          orderItems: { none: { order: { status: 'AWAITING_CONFIRMATION' } } },
        },
        include: { tenant: true },
      });
      for (const inv of invoices) {
        sent += await this.notifications.notify(inv.tenant.userId, {
          type: stage.type,
          title: stage.title(inv.period),
          body: stage.body(formatPaise(inv.amountDue - inv.amountPaid), inv.dueDate),
          data: { invoiceId: inv.id },
          email: stage.email,
          dedupeKey: `due:${inv.id}:${stage.key}`,
        });
      }
    }
    return sent;
  }

  /** Owners with UPI payments submitted more than 12 hours ago and not yet confirmed or rejected. One a day. */
  async sendOwnerPendingReminders(now = new Date()): Promise<number> {
    const groups = await this.prisma.paymentOrder.groupBy({
      by: ['ownerId'],
      where: { status: 'AWAITING_CONFIRMATION', utrSubmittedAt: { lt: new Date(now.getTime() - 12 * 3600_000) } },
      _count: { _all: true },
      _sum: { amountTotal: true },
    });
    const day = todayIst(now).toISOString().slice(0, 10);
    let sent = 0;
    for (const g of groups) {
      const n = g._count._all;
      sent += await this.notifications.notify(g.ownerId, {
        type: 'payments.pending_reminder',
        title: `${n} payment${n === 1 ? '' : 's'} waiting for you`,
        body: `Tenants say they paid ${formatPaise(g._sum.amountTotal ?? 0n)} by UPI. Check your bank app and confirm, so their rent shows as paid.`,
        email: true,
        dedupeKey: `pending:${day}`,
      });
    }
    return sent;
  }
}
