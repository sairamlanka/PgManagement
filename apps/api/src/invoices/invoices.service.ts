import { BadRequestException, Injectable, Logger, NotFoundException } from '@nestjs/common';
import { InvoiceStatus, Prisma } from '@prisma/client';
import { randomInt } from 'crypto';
import { AuditService } from '../audit/audit.service';
import { PERIOD_RULE, periodBounds, periodOf } from '../common/period';
import { NotificationsService } from '../notifications/notifications.service';
import { formatPaise, periodLabel, shortDate } from '../common/money';
import { PrismaService } from '../prisma/prisma.service';

const CODE = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

export function newInvoiceNo(period: string): string {
  let s = '';
  for (let i = 0; i < 6; i++) s += CODE[randomInt(CODE.length)];
  return `INV-${period.replace('-', '')}-${s}`;
}

/**
 * Rent for a tenancy in a period, in paise. The joining month and the check-out month are prorated by day;
 * every other month is the full monthly rent.
 */
export function rentForPeriod(monthlyRent: bigint, period: string, joiningDate: Date, checkoutDate: Date | null): bigint {
  const { start, end, days } = periodBounds(period);
  const from = joiningDate > start ? joiningDate : start;
  const to = checkoutDate && checkoutDate < end ? checkoutDate : end;
  if (to < from) return 0n;
  const occupied = Math.round((to.getTime() - from.getTime()) / 86_400_000) + 1;
  if (occupied >= days) return monthlyRent;
  // Round to the nearest rupee so tenants see clean amounts.
  const paise = (monthlyRent * BigInt(occupied)) / BigInt(days);
  return ((paise + 50n) / 100n) * 100n;
}

type InvoiceRow = Prisma.InvoiceGetPayload<{ include: { tenant: { include: { user: true } }; tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } } } }>;

export function shapeInvoice(i: InvoiceRow) {
  return {
    id: i.id,
    invoiceNo: i.invoiceNo,
    period: i.period,
    amountDuePaise: i.amountDue,
    amountPaidPaise: i.amountPaid,
    outstandingPaise: i.status === 'VOID' ? 0n : i.amountDue - i.amountPaid,
    dueDate: i.dueDate,
    status: i.status,
    tenantId: i.tenantId,
    tenantName: i.tenant.user.fullName,
    propertyName: i.tenancy.bed.room.property.name,
    roomNumber: i.tenancy.bed.room.roomNumber,
    bedLabel: i.tenancy.bed.label,
  };
}

@Injectable()
export class InvoicesService {
  private readonly logger = new Logger('Invoices');

  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationsService,
  ) {}

  readonly include = {
    tenant: { include: { user: true } },
    tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } },
  } as const;

  /**
   * Creates the period's invoice for every tenancy that overlaps it. Safe to run any number of times:
   * the (tenancy, period) unique key means existing invoices are skipped.
   */
  async generateForPeriod(period: string, ownerId?: string): Promise<number> {
    if (!PERIOD_RULE.test(period)) throw new BadRequestException({ code: 'INVALID_PERIOD', message: 'Period must be YYYY-MM' });
    const { start, end } = periodBounds(period);
    const tenancies = await this.prisma.tenancy.findMany({
      where: {
        joiningDate: { lte: end },
        OR: [{ checkoutDate: null }, { checkoutDate: { gte: start } }],
        tenant: ownerId ? { ownerId } : undefined,
        invoices: { none: { period } },
      },
      include: { tenant: true, bed: { include: { room: { include: { property: true } } } } },
    });
    let created = 0;
    for (const t of tenancies) {
      const amount = rentForPeriod(t.monthlyRent, period, t.joiningDate, t.checkoutDate);
      if (amount <= 0n) continue;
      const dueDay = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth(), t.bed.room.property.rentDueDay));
      const dueDate = periodOf(t.joiningDate) === period && t.joiningDate > dueDay ? t.joiningDate : dueDay;
      try {
        await this.prisma.invoice.create({
          data: {
            invoiceNo: newInvoiceNo(period),
            tenancyId: t.id,
            tenantId: t.tenantId,
            ownerId: t.tenant.ownerId,
            propertyId: t.bed.room.propertyId,
            period,
            amountDue: amount,
            dueDate,
          },
        });
        created++;
        await this.notifications.notify(t.tenant.userId, {
          type: 'invoice.generated',
          title: `Rent for ${periodLabel(period)}`,
          body: `${formatPaise(amount)} is due on ${shortDate(dueDate)} at ${t.bed.room.property.name}.`,
          data: { period },
          email: true,
        });
      } catch (e) {
        // Another run created it first; that's fine.
        if (!(e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002')) throw e;
      }
    }
    if (created) {
      this.logger.log(`Generated ${created} invoices for ${period}${ownerId ? ' (one owner)' : ''}`);
      await this.audit.log({ actorUserId: ownerId ?? null, action: 'invoice.generate', metadata: { period, created } });
    }
    return created;
  }

  async listForOwner(ownerId: string, q: { period?: string; status?: InvoiceStatus; propertyId?: string; tenantId?: string }) {
    const rows = await this.prisma.invoice.findMany({
      where: { ownerId, period: q.period, status: q.status, propertyId: q.propertyId, tenantId: q.tenantId },
      include: this.include,
      orderBy: [{ period: 'desc' }, { dueDate: 'asc' }],
      take: 500,
    });
    return rows.map(shapeInvoice);
  }

  async listForTenant(tenantId: string) {
    const rows = await this.prisma.invoice.findMany({
      where: { tenantId, status: { not: 'VOID' } },
      include: this.include,
      orderBy: { period: 'desc' },
      take: 60,
    });
    return rows.map(shapeInvoice);
  }

  async getForTenant(tenantId: string, invoiceId: string) {
    const row = await this.prisma.invoice.findFirst({ where: { id: invoiceId, tenantId }, include: this.include });
    if (!row) throw new NotFoundException({ code: 'NOT_FOUND', message: 'Not found' });
    return shapeInvoice(row);
  }

  /** Owner voids an invoice raised in error. Only unpaid invoices can be voided. */
  async void(ownerId: string, invoiceId: string) {
    const res = await this.prisma.invoice.updateMany({
      where: { id: invoiceId, ownerId, status: 'UNPAID', amountPaid: 0n },
      data: { status: 'VOID' },
    });
    if (res.count !== 1) throw new BadRequestException({ code: 'CANNOT_VOID', message: 'Only unpaid invoices can be cancelled' });
    await this.audit.log({ actorUserId: ownerId, action: 'invoice.void', entityType: 'invoice', entityId: invoiceId });
  }
}
