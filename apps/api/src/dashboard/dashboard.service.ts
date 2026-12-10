import { ForbiddenException, Injectable } from '@nestjs/common';
import { BedStatus } from '@prisma/client';
import { maskId } from '../common/crypto.util';
import { currentPeriod, periodBounds, todayIst } from '../common/period';
import { InvoicesService } from '../invoices/invoices.service';
import { PrismaService } from '../prisma/prisma.service';

@Injectable()
export class DashboardService {
  constructor(private readonly prisma: PrismaService, private readonly invoices: InvoicesService) {}

  /** Owner dashboard. All numbers are scoped to the owner, optionally to one property. */
  async owner(ownerId: string, propertyId?: string) {
    const period = currentPeriod();
    const { start, end } = periodBounds(period);
    const propertyWhere = { ownerId, archivedAt: null, id: propertyId };

    const [properties, rooms, bedGroups, activeTenants, collected, outstanding, pendingInvoices] = await Promise.all([
      this.prisma.property.count({ where: propertyWhere }),
      this.prisma.room.count({ where: { property: propertyWhere } }),
      this.prisma.bed.groupBy({ by: ['status'], where: { room: { property: propertyWhere } }, _count: true }),
      this.prisma.tenancy.count({ where: { status: 'ACTIVE', bed: { room: { property: propertyWhere } } } }),
      // Money confirmed as received this month (direct UPI confirmed by the owner, or recorded cash).
      this.prisma.receipt.aggregate({
        _sum: { amount: true },
        where: {
          invoice: { ownerId, propertyId },
          payment: { confirmedAt: { gte: start, lt: new Date(end.getTime() + 86_400_000) } },
        },
      }),
      this.prisma.invoice.aggregate({
        _sum: { amountDue: true, amountPaid: true },
        where: { ownerId, propertyId, status: { in: ['UNPAID', 'PARTIAL'] }, period: { lte: period } },
      }),
      this.prisma.invoice.findMany({
        where: { ownerId, propertyId, status: { in: ['UNPAID', 'PARTIAL'] }, period: { lte: period } },
        include: this.invoices.include,
        orderBy: { dueDate: 'asc' },
      }),
    ]);

    const beds: Record<BedStatus, number> = { AVAILABLE: 0, OCCUPIED: 0, RESERVED: 0, MAINTENANCE: 0 };
    for (const g of bedGroups) beds[g.status] = g._count;
    const totalBeds = Object.values(beds).reduce((a, b) => a + b, 0);

    // Group pending invoices per tenant: total outstanding and the oldest due date.
    const today = todayIst();
    const byTenant = new Map<string, { tenantId: string; tenantName: string; place: string; outstandingPaise: bigint; oldestDue: Date; overdue: boolean; invoices: number }>();
    for (const i of pendingInvoices) {
      const owed = i.amountDue - i.amountPaid;
      const cur = byTenant.get(i.tenantId);
      if (cur) {
        cur.outstandingPaise += owed;
        cur.invoices++;
        cur.overdue ||= i.dueDate < today;
      } else {
        byTenant.set(i.tenantId, {
          tenantId: i.tenantId,
          tenantName: i.tenant.user.fullName,
          place: `${i.tenancy.bed.room.property.name} · Room ${i.tenancy.bed.room.roomNumber} · Bed ${i.tenancy.bed.label}`,
          outstandingPaise: owed,
          oldestDue: i.dueDate,
          overdue: i.dueDate < today,
          invoices: 1,
        });
      }
    }
    const pendingTenants = [...byTenant.values()].sort((a, b) => a.oldestDue.getTime() - b.oldestDue.getTime());

    return {
      period,
      properties,
      rooms,
      beds: { total: totalBeds, ...beds },
      tenants: activeTenants,
      collectedThisMonthPaise: collected._sum.amount ?? 0n,
      pendingPaise: (outstanding._sum.amountDue ?? 0n) - (outstanding._sum.amountPaid ?? 0n),
      pendingTenants,
    };
  }

  /** Tenant home: only the caller's own data. */
  async tenantHome(userId: string) {
    const tenant = await this.prisma.tenant.findUnique({
      where: { userId },
      include: {
        user: true,
        tenancies: { where: { status: 'ACTIVE' }, include: { bed: { include: { room: { include: { property: true } } } } } },
      },
    });
    if (!tenant) throw new ForbiddenException();
    const period = currentPeriod();
    const tenancy = tenant.tenancies[0];
    const invoices = await this.invoices.listForTenant(tenant.id);
    const open = invoices.filter((i) => i.status === 'UNPAID' || i.status === 'PARTIAL');
    const thisMonth = invoices.find((i) => i.period === period) ?? null;
    const nextDue = open.map((i) => i.dueDate).sort((a, b) => a.getTime() - b.getTime())[0] ?? null;

    const receipts = await this.prisma.receipt.findMany({
      where: { beneficiaryTenantId: tenant.id },
      include: { invoice: true, payment: true },
      orderBy: { createdAt: 'desc' },
      take: 5,
    });

    return {
      fullName: tenant.user.fullName,
      tenantCode: tenant.tenantCode,
      idMasked: maskId(tenant.idLast4),
      stay: tenancy
        ? {
            propertyName: tenancy.bed.room.property.name,
            propertyAddress: tenancy.bed.room.property.address,
            roomNumber: tenancy.bed.room.roomNumber,
            bedLabel: tenancy.bed.label,
            monthlyRentPaise: tenancy.monthlyRent,
            joiningDate: tenancy.joiningDate,
            rentDueDay: tenancy.bed.room.property.rentDueDay,
          }
        : null,
      currentMonth: thisMonth,
      outstandingPaise: open.reduce((sum, i) => sum + i.outstandingPaise, 0n),
      nextDueDate: nextDue,
      openInvoices: open,
      recentPayments: receipts.map((r) => ({
        receiptId: r.id,
        receiptNo: r.receiptNo,
        period: r.invoice.period,
        amountPaise: r.amount,
        paidAt: r.payment.confirmedAt,
        paidBySelf: r.payerUserId === userId,
      })),
    };
  }

  async tenantIdFor(userId: string) {
    const t = await this.prisma.tenant.findUnique({ where: { userId }, select: { id: true } });
    if (!t) throw new ForbiddenException();
    return t.id;
  }
}
