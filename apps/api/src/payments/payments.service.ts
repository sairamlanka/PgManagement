import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { InvoiceStatus, PaymentMethod, PaymentOrderStatus, Prisma } from '@prisma/client';
import { randomInt } from 'crypto';
import { AuditService } from '../audit/audit.service';
import { NotificationsService } from '../notifications/notifications.service';
import { formatPaise, periodLabel } from '../common/money';
import { PrismaService } from '../prisma/prisma.service';
import { ConfirmOrderDto, OfflinePaymentDto } from './dto/payments.dto';
import { renderReceiptPdf } from './receipt-pdf';
import { buildUpiUrl, shortName } from './upi';

const CODE = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const code = (n: number) => Array.from({ length: n }, () => CODE[randomInt(CODE.length)]).join('');
const notFound = () => new NotFoundException({ code: 'NOT_FOUND', message: 'Not found' });
/** An order the tenant hasn't attached a UTR to is released after this long. */
export const ORDER_TTL_MS = 24 * 60 * 60 * 1000;
const OPEN_INVOICE: InvoiceStatus[] = ['UNPAID', 'PARTIAL'];

type Tx = Prisma.TransactionClient;

const orderInclude = {
  items: {
    include: {
      invoice: { include: { tenant: { include: { user: true } }, tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } } } },
    },
  },
  payer: true,
  payments: true,
} satisfies Prisma.PaymentOrderInclude;
type OrderRow = Prisma.PaymentOrderGetPayload<{ include: typeof orderInclude }>;

/**
 * Direct-to-owner UPI payments. Money goes from the tenant's UPI app straight to the owner's UPI ID;
 * the platform never holds funds. An invoice becomes PAID only when the owner confirms receipt.
 */
@Injectable()
export class PaymentsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationsService,
  ) {}

  // ---------------- tenant side ----------------

  /**
   * Finds another tenant to pay for, by exact mobile number or tenant ID, within the payer's own PG owner.
   * Returns only what's needed to pay: a short name, PG name and open invoice amounts.
   */
  async lookupPayee(payerUserId: string, q: { phone?: string; code?: string }) {
    const payer = await this.payerTenant(payerUserId);
    const target = await this.prisma.tenant.findFirst({
      where: {
        ownerId: payer.ownerId,
        id: { not: payer.id },
        user: { status: { not: 'DISABLED' }, ...(q.phone ? { phone: q.phone } : {}) },
        ...(q.phone ? {} : { tenantCode: q.code }),
      },
      include: {
        user: true,
        invoices: { where: { status: { in: OPEN_INVOICE } }, orderBy: { period: 'asc' }, include: { tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } } } },
      },
    });
    await this.audit.log({ actorUserId: payerUserId, action: 'payee.lookup', metadata: { found: !!target, by: q.phone ? 'phone' : 'code' } });
    if (!target) throw new NotFoundException({ code: 'PAYEE_NOT_FOUND', message: 'No tenant in your PG matches that mobile number or tenant ID' });
    const property = target.invoices[0]?.tenancy.bed.room.property.name ?? null;
    return {
      displayName: shortName(target.user.fullName),
      propertyName: property,
      outstandingPaise: target.invoices.reduce((s, i) => s + (i.amountDue - i.amountPaid), 0n),
      invoices: target.invoices.map((i) => ({ id: i.id, period: i.period, outstandingPaise: i.amountDue - i.amountPaid, dueDate: i.dueDate })),
    };
  }

  /**
   * Creates a payment order for one or more invoices (own and/or other tenants'). Amounts always come from the
   * database, never the app. Invoice rows are locked so two payers can't open payments for the same invoice.
   */
  async createOrder(payerUserId: string, invoiceIds: string[], idempotencyKey: string | undefined) {
    const key = (idempotencyKey ?? '').trim();
    if (!/^[A-Za-z0-9_-]{8,64}$/.test(key)) {
      throw new BadRequestException({ code: 'IDEMPOTENCY_KEY_REQUIRED', message: 'Idempotency-Key header (8-64 characters) is required' });
    }
    const existing = await this.prisma.paymentOrder.findUnique({ where: { payerUserId_idempotencyKey: { payerUserId, idempotencyKey: key } }, include: orderInclude });
    if (existing) return this.shapeOrderForPayer(existing, payerUserId);
    const payer = await this.payerTenant(payerUserId);

    try {
      const orderId = await this.prisma.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT id FROM invoices WHERE id = ANY(${invoiceIds}::uuid[]) ORDER BY id FOR UPDATE`;
        // A concurrent request with the same key may have finished while we waited for the lock.
        const raced = await tx.paymentOrder.findUnique({ where: { payerUserId_idempotencyKey: { payerUserId, idempotencyKey: key } } });
        if (raced) return raced.id;
        const invoices = await tx.invoice.findMany({
          where: { id: { in: invoiceIds } },
          include: { tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } } },
        });
        // Unknown ids and other owners' invoices look the same: not found.
        if (invoices.length !== invoiceIds.length || invoices.some((i) => i.ownerId !== payer.ownerId)) throw notFound();
        if (invoices.some((i) => !OPEN_INVOICE.includes(i.status))) {
          throw new ConflictException({ code: 'INVOICE_NOT_OPEN', message: 'One of these invoices is already paid' });
        }
        const busy = await tx.paymentOrderItem.count({
          where: {
            invoiceId: { in: invoiceIds },
            order: {
              OR: [{ status: 'AWAITING_CONFIRMATION' }, { status: 'CREATED', expiresAt: { gt: new Date() } }],
            },
          },
        });
        if (busy) throw new ConflictException({ code: 'INVOICE_IN_PAYMENT', message: 'A payment for one of these invoices is already in progress' });

        const properties = new Map(invoices.map((i) => [i.tenancy.bed.room.property.id, i.tenancy.bed.room.property]));
        const vpas = new Set([...properties.values()].map((p) => p.upiVpa));
        if (vpas.has(null)) throw new BadRequestException({ code: 'UPI_NOT_SET', message: 'Your PG owner has not added a UPI ID yet' });
        if (vpas.size > 1) throw new BadRequestException({ code: 'MULTIPLE_PAYEES', message: 'These rents go to different UPI IDs. Pay them separately.' });
        const property = [...properties.values()][0];

        const total = invoices.reduce((s, i) => s + (i.amountDue - i.amountPaid), 0n);
        const order = await tx.paymentOrder.create({
          data: {
            reference: `PG${code(8)}`,
            payerUserId,
            ownerId: payer.ownerId,
            propertyId: property.id,
            amountTotal: total,
            payeeVpa: property.upiVpa!,
            idempotencyKey: key,
            expiresAt: new Date(Date.now() + ORDER_TTL_MS),
            items: {
              create: invoices.map((i) => ({ invoiceId: i.id, beneficiaryTenantId: i.tenantId, amount: i.amountDue - i.amountPaid })),
            },
          },
        });
        await this.audit.log(
          { actorUserId: payerUserId, action: 'payment.order_created', entityType: 'payment_order', entityId: order.id, metadata: { invoices: invoiceIds.length, amountPaise: total.toString() } },
          tx,
        );
        return order.id;
      });
      const order = await this.prisma.paymentOrder.findUniqueOrThrow({ where: { id: orderId }, include: orderInclude });
      return this.shapeOrderForPayer(order, payerUserId);
    } catch (e) {
      // A double tap with the same key raced us: return the order the other request created.
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        const again = await this.prisma.paymentOrder.findUnique({ where: { payerUserId_idempotencyKey: { payerUserId, idempotencyKey: key } }, include: orderInclude });
        if (again) return this.shapeOrderForPayer(again, payerUserId);
      }
      throw e;
    }
  }

  /** Tenant adds the 12-digit UPI reference after paying; the owner is then asked to confirm. */
  async submitUtr(payerUserId: string, orderId: string, utr: string) {
    const order = await this.prisma.paymentOrder.findFirst({ where: { id: orderId, payerUserId } });
    if (!order) throw notFound();
    if (order.status !== 'CREATED' && order.status !== 'AWAITING_CONFIRMATION' && order.status !== 'EXPIRED') {
      throw new ConflictException({ code: 'ORDER_CLOSED', message: 'This payment has already been confirmed or rejected' });
    }
    try {
      await this.prisma.paymentOrder.update({
        where: { id: orderId },
        data: { utr, utrSubmittedAt: new Date(), status: 'AWAITING_CONFIRMATION' },
      });
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException({ code: 'DUPLICATE_UTR', message: 'This UPI reference has already been used for another payment' });
      }
      throw e;
    }
    await this.audit.log({ actorUserId: payerUserId, action: 'payment.utr_submitted', entityType: 'payment_order', entityId: orderId });
    const payer = await this.prisma.user.findUniqueOrThrow({ where: { id: payerUserId } });
    await this.notifications.notify(order.ownerId, {
      type: 'payment.awaiting_confirmation',
      title: 'Payment to confirm',
      body: `${shortName(payer.fullName)} says they paid ${formatPaise(order.amountTotal)} by UPI. Check your bank app, then confirm it.`,
      data: { orderId },
    });
    return this.orderForPayer(payerUserId, orderId);
  }

  async cancelOrder(payerUserId: string, orderId: string) {
    const res = await this.prisma.paymentOrder.updateMany({ where: { id: orderId, payerUserId, status: 'CREATED' }, data: { status: 'EXPIRED' } });
    if (res.count !== 1) throw new ConflictException({ code: 'ORDER_CLOSED', message: 'Only a payment you have not submitted can be cancelled' });
    await this.audit.log({ actorUserId: payerUserId, action: 'payment.order_cancelled', entityType: 'payment_order', entityId: orderId });
  }

  async orderForPayer(payerUserId: string, orderId: string) {
    const order = await this.prisma.paymentOrder.findFirst({ where: { id: orderId, payerUserId }, include: orderInclude });
    if (!order) throw notFound();
    return this.shapeOrderForPayer(order, payerUserId);
  }

  async ordersForPayer(payerUserId: string) {
    const orders = await this.prisma.paymentOrder.findMany({ where: { payerUserId }, include: orderInclude, orderBy: { createdAt: 'desc' }, take: 50 });
    return orders.map((o) => this.shapeOrderForPayer(o, payerUserId));
  }

  /** Tenant's history: payments they made (for anyone) and payments made for them. */
  async tenantHistory(userId: string) {
    const me = await this.payerTenant(userId);
    const receipts = await this.prisma.receipt.findMany({
      where: { OR: [{ beneficiaryTenantId: me.id }, { payerUserId: userId }] },
      include: { invoice: { include: { tenant: { include: { user: true } } } }, payment: { include: { order: { include: { payer: true } } } } },
      orderBy: { createdAt: 'desc' },
      take: 100,
    });
    return receipts.map((r) => {
      const forMe = r.beneficiaryTenantId === me.id;
      const byMe = r.payerUserId === userId;
      return {
        receiptId: r.id,
        receiptNo: r.receiptNo,
        period: r.invoice.period,
        amountPaise: r.amount,
        paidAt: r.payment.confirmedAt,
        method: r.payment.method,
        utr: byMe ? r.payment.utr : null,
        direction: forMe && byMe ? 'SELF' : byMe ? 'PAID_FOR_OTHER' : 'PAID_FOR_ME',
        // Only a short name of the other party is shown.
        otherParty: forMe && byMe ? null : byMe ? shortName(r.invoice.tenant.user.fullName) : r.payment.order ? shortName(r.payment.order.payer.fullName) : null,
      };
    });
  }

  // ---------------- owner side ----------------

  async ordersForOwner(ownerId: string, status?: PaymentOrderStatus) {
    const orders = await this.prisma.paymentOrder.findMany({
      where: { ownerId, status: status ?? { in: ['AWAITING_CONFIRMATION', 'CREATED'] } },
      include: orderInclude,
      orderBy: [{ utrSubmittedAt: 'desc' }, { createdAt: 'desc' }],
      take: 200,
    });
    return orders.map((o) => this.shapeOrderForOwner(o));
  }

  /**
   * Owner confirms the money arrived. One transaction: lock the order and its invoices, record the payment,
   * apply it to each invoice in turn, issue one receipt per tenant. Confirming twice is a no-op.
   */
  async confirm(ownerId: string, orderId: string, dto: ConfirmOrderDto) {
    const confirmedNow = await this.prisma.$transaction(async (tx) => {
      const order = await this.lockOrder(tx, ownerId, orderId);
      if (order.status === 'CONFIRMED') return false;
      if (order.status === 'REJECTED') throw new ConflictException({ code: 'ORDER_REJECTED', message: 'This payment was rejected' });
      if (dto.utr && order.utr && dto.utr !== order.utr) throw new BadRequestException({ code: 'UTR_MISMATCH', message: 'The tenant entered a different UPI reference' });
      const utr = order.utr ?? dto.utr ?? null;
      if (utr && !order.utr) {
        const clash = await tx.paymentOrder.count({ where: { ownerId, utr, id: { not: orderId } } });
        if (clash) throw new ConflictException({ code: 'DUPLICATE_UTR', message: 'This UPI reference has already been used for another payment' });
        await tx.paymentOrder.update({ where: { id: orderId }, data: { utr } });
      }

      const items = await tx.paymentOrderItem.findMany({ where: { orderId }, orderBy: { id: 'asc' } });
      const invoiceIds = items.map((i) => i.invoiceId);
      await tx.$queryRaw`SELECT id FROM invoices WHERE id = ANY(${invoiceIds}::uuid[]) ORDER BY id FOR UPDATE`;
      const received = dto.amountReceivedPaise !== undefined ? BigInt(dto.amountReceivedPaise) : order.amountTotal;

      const payment = await tx.payment.create({
        data: {
          orderId,
          ownerId,
          amountReceived: received,
          method: PaymentMethod.UPI,
          utr,
          note: utr ? null : 'Confirmed without UTR',
          confirmedByUserId: ownerId,
        },
      });
      let remaining = received;
      for (const item of items) {
        if (remaining <= 0n) break;
        const inv = await tx.invoice.findUniqueOrThrow({ where: { id: item.invoiceId } });
        const outstanding = inv.status === 'VOID' ? 0n : inv.amountDue - inv.amountPaid;
        const applied = [remaining, item.amount, outstanding].reduce((a, b) => (b < a ? b : a));
        if (applied <= 0n) continue;
        await this.applyToInvoice(tx, inv.id, applied);
        await tx.receipt.create({
          data: {
            receiptNo: `RCT-${inv.period.replace('-', '')}-${code(6)}`,
            invoiceId: inv.id,
            paymentId: payment.id,
            beneficiaryTenantId: item.beneficiaryTenantId,
            payerUserId: order.payer_user_id,
            amount: applied,
          },
        });
        remaining -= applied;
      }
      if (remaining > 0n) {
        await tx.payment.update({ where: { id: payment.id }, data: { note: `${payment.note ? `${payment.note}. ` : ''}Excess of ${remaining} paise not applied to any invoice` } });
      }
      await tx.paymentOrder.update({ where: { id: orderId }, data: { status: 'CONFIRMED' } });
      await this.audit.log(
        {
          actorUserId: ownerId,
          action: 'payment.confirmed',
          entityType: 'payment_order',
          entityId: orderId,
          metadata: { paymentId: payment.id, receivedPaise: received.toString(), expectedPaise: order.amount_total.toString(), unappliedPaise: remaining.toString(), withUtr: !!utr },
        },
        tx,
      );
      return true;
    });
    const row = await this.prisma.paymentOrder.findUniqueOrThrow({ where: { id: orderId }, include: orderInclude });
    if (confirmedNow) await this.notifyConfirmed(row);
    return this.shapeOrderForOwner(row);
  }

  async reject(ownerId: string, orderId: string, reason: string) {
    await this.prisma.$transaction(async (tx) => {
      const order = await this.lockOrder(tx, ownerId, orderId);
      if (order.status !== 'AWAITING_CONFIRMATION' && order.status !== 'CREATED') {
        throw new ConflictException({ code: 'ORDER_CLOSED', message: 'Only a pending payment can be rejected' });
      }
      await tx.paymentOrder.update({ where: { id: orderId }, data: { status: 'REJECTED', rejectReason: reason } });
      await this.audit.log({ actorUserId: ownerId, action: 'payment.rejected', entityType: 'payment_order', entityId: orderId, metadata: { reason } }, tx);
    });
    const row = await this.prisma.paymentOrder.findUniqueOrThrow({ where: { id: orderId }, include: orderInclude });
    await this.notifications.notify(row.payerUserId, {
      type: 'payment.rejected',
      title: 'Payment not confirmed',
      body: `Your PG owner couldn't confirm your payment of ${formatPaise(row.amountTotal)}. Reason: ${reason}. Please check with them.`,
      data: { orderId },
      email: true,
    });
    return this.shapeOrderForOwner(row);
  }

  /** Owner records cash, a bank transfer or a UPI payment made outside the app. */
  async recordOffline(ownerId: string, dto: OfflinePaymentDto) {
    const result = await this.prisma.$transaction(async (tx) => {
      const rows = await tx.$queryRaw<{ id: string }[]>`SELECT id FROM invoices WHERE id = ${dto.invoiceId}::uuid AND owner_id = ${ownerId}::uuid FOR UPDATE`;
      if (!rows.length) throw notFound();
      const inv = await tx.invoice.findUniqueOrThrow({ where: { id: dto.invoiceId }, include: { tenant: true } });
      const outstanding = inv.amountDue - inv.amountPaid;
      if (!OPEN_INVOICE.includes(inv.status) || outstanding <= 0n) throw new ConflictException({ code: 'INVOICE_NOT_OPEN', message: 'This invoice is already paid' });
      const amount = BigInt(dto.amountPaise);
      if (amount > outstanding) throw new BadRequestException({ code: 'AMOUNT_TOO_HIGH', message: 'Amount is more than what is due on this invoice' });
      const payment = await tx.payment.create({
        data: {
          ownerId,
          amountReceived: amount,
          method: dto.method as PaymentMethod,
          utr: dto.reference ?? null,
          note: ['Recorded by owner', dto.note].filter(Boolean).join('. '),
          confirmedByUserId: ownerId,
        },
      });
      await this.applyToInvoice(tx, inv.id, amount);
      const receipt = await tx.receipt.create({
        data: {
          receiptNo: `RCT-${inv.period.replace('-', '')}-${code(6)}`,
          invoiceId: inv.id,
          paymentId: payment.id,
          beneficiaryTenantId: inv.tenantId,
          payerUserId: inv.tenant.userId,
          amount,
        },
      });
      await this.audit.log(
        { actorUserId: ownerId, action: 'payment.recorded_offline', entityType: 'invoice', entityId: inv.id, metadata: { method: dto.method, amountPaise: amount.toString(), paymentId: payment.id } },
        tx,
      );
      return { paymentId: payment.id, receiptId: receipt.id, tenantUserId: inv.tenant.userId, period: inv.period, amount };
    });
    const label = { CASH: 'in cash', BANK_TRANSFER: 'by bank transfer', UPI: 'by UPI' }[dto.method as PaymentMethod] ?? '';
    await this.notifications.notify(result.tenantUserId, {
      type: 'payment.recorded',
      title: 'Payment received',
      body: `Your PG owner recorded ${formatPaise(result.amount)} ${label} for ${periodLabel(result.period)} rent. Your receipt is ready.`,
      data: { receiptId: result.receiptId },
      email: true,
    });
    return { paymentId: result.paymentId, receiptId: result.receiptId };
  }

  /** Owner's collections ledger: every confirmed payment with payer and beneficiaries kept apart. */
  async ledger(ownerId: string, from?: string, to?: string) {
    const payments = await this.prisma.payment.findMany({
      where: {
        ownerId,
        confirmedAt: { gte: from ? new Date(`${from}T00:00:00+05:30`) : undefined, lt: to ? new Date(new Date(`${to}T00:00:00+05:30`).getTime() + 86_400_000) : undefined },
      },
      include: {
        order: { include: { payer: true } },
        receipts: { include: { invoice: { include: { tenant: { include: { user: true } }, tenancy: { include: { bed: { include: { room: true } } } } } } } },
      },
      orderBy: { confirmedAt: 'desc' },
      take: 500,
    });
    return payments.map((p) => ({
      paymentId: p.id,
      confirmedAt: p.confirmedAt,
      method: p.method,
      amountReceivedPaise: p.amountReceived,
      utr: p.utr,
      note: p.note,
      orderReference: p.order?.reference ?? null,
      payerName: p.order?.payer.fullName ?? p.receipts[0]?.invoice.tenant.user.fullName ?? null,
      beneficiaries: p.receipts.map((r) => ({
        receiptId: r.id,
        receiptNo: r.receiptNo,
        tenantId: r.beneficiaryTenantId,
        tenantName: r.invoice.tenant.user.fullName,
        room: r.invoice.tenancy.bed.room.roomNumber,
        period: r.invoice.period,
        amountPaise: r.amount,
      })),
    }));
  }

  /** Receipt PDF for the owner, the payer or the beneficiary only. */
  async receiptPdf(userId: string, receiptId: string) {
    const r = await this.prisma.receipt.findUnique({
      where: { id: receiptId },
      include: {
        payment: { include: { order: { include: { payer: true } } } },
        invoice: {
          include: {
            tenant: { include: { user: true, owner: { include: { user: true } } } },
            tenancy: { include: { bed: { include: { room: { include: { property: true } } } } } },
          },
        },
      },
    });
    if (!r) throw notFound();
    const allowed = r.invoice.ownerId === userId || r.payerUserId === userId || r.invoice.tenant.userId === userId;
    if (!allowed) throw notFound();
    const property = r.invoice.tenancy.bed.room.property;
    const payer = r.payment.order?.payer;
    const pdf = await renderReceiptPdf({
      receiptNo: r.receiptNo,
      issuedAt: r.createdAt,
      propertyName: property.name,
      propertyAddress: `${property.address}, ${property.city}`,
      ownerName: r.invoice.tenant.owner.businessName ?? r.invoice.tenant.owner.user.fullName,
      tenantName: r.invoice.tenant.user.fullName,
      roomBed: `Room ${r.invoice.tenancy.bed.room.roomNumber}, Bed ${r.invoice.tenancy.bed.label}`,
      period: r.invoice.period,
      invoiceNo: r.invoice.invoiceNo,
      amountPaise: r.amount,
      method: r.payment.method === 'BANK_TRANSFER' ? 'Bank transfer' : r.payment.method === 'CASH' ? 'Cash' : 'UPI',
      utr: r.payment.utr,
      paidBy: payer && payer.id !== r.invoice.tenant.userId ? shortName(payer.fullName) : null,
    });
    await this.audit.log({ actorUserId: userId, action: 'receipt.download', entityType: 'receipt', entityId: receiptId });
    return { filename: `${r.receiptNo}.pdf`, pdf };
  }

  /** Releases orders that never got a UTR. Run by the scheduler. */
  async expireStaleOrders(now = new Date()) {
    const res = await this.prisma.paymentOrder.updateMany({ where: { status: 'CREATED', expiresAt: { lte: now } }, data: { status: 'EXPIRED' } });
    return res.count;
  }

  // ---------------- helpers ----------------

  private async applyToInvoice(tx: Tx, invoiceId: string, amount: bigint) {
    const inv = await tx.invoice.findUniqueOrThrow({ where: { id: invoiceId } });
    const paid = inv.amountPaid + amount;
    await tx.invoice.update({ where: { id: invoiceId }, data: { amountPaid: paid, status: paid >= inv.amountDue ? 'PAID' : 'PARTIAL' } });
  }

  /** Tells the payer, and each tenant whose rent they covered, that the owner confirmed the money. */
  private async notifyConfirmed(order: OrderRow) {
    const received = order.payments.reduce((a, p) => a + p.amountReceived, 0n);
    await this.notifications.notify(order.payerUserId, {
      type: 'payment.confirmed',
      title: 'Payment confirmed',
      body: `Your PG owner confirmed ${formatPaise(received)}. Your receipt is ready.`,
      data: { orderId: order.id },
      email: true,
    });
    const byTenant = new Map<string, { userId: string; periods: string[] }>();
    for (const item of order.items) {
      const user = item.invoice.tenant.user;
      if (user.id === order.payerUserId) continue;
      const entry = byTenant.get(user.id) ?? { userId: user.id, periods: [] };
      entry.periods.push(periodLabel(item.invoice.period));
      byTenant.set(user.id, entry);
    }
    for (const { userId, periods } of byTenant.values()) {
      await this.notifications.notify(userId, {
        type: 'payment.confirmed',
        title: 'Your rent was paid',
        body: `${shortName(order.payer.fullName)} paid your rent for ${periods.join(', ')}. Your receipt is ready.`,
        data: { orderId: order.id },
        email: true,
      });
    }
  }

  private async lockOrder(tx: Tx, ownerId: string, orderId: string) {
    const rows = await tx.$queryRaw<{ id: string; status: PaymentOrderStatus; utr: string | null; amount_total: bigint; payer_user_id: string }[]>`
      SELECT id, status, utr, amount_total, payer_user_id FROM payment_orders
      WHERE id = ${orderId}::uuid AND owner_id = ${ownerId}::uuid FOR UPDATE`;
    if (!rows.length) throw notFound();
    const r = rows[0];
    return { ...r, amountTotal: r.amount_total };
  }

  private async payerTenant(userId: string) {
    const t = await this.prisma.tenant.findUnique({ where: { userId } });
    if (!t) throw new ForbiddenException();
    return t;
  }

  private shapeItems(o: OrderRow, forOwner: boolean, payerUserId?: string) {
    return o.items.map((i) => {
      const own = i.invoice.tenant.userId === payerUserId;
      return {
        invoiceId: i.invoiceId,
        period: i.invoice.period,
        amountPaise: i.amount,
        isSelf: own,
        beneficiaryName: forOwner || own ? i.invoice.tenant.user.fullName : shortName(i.invoice.tenant.user.fullName),
        ...(forOwner
          ? { tenantId: i.invoice.tenantId, room: i.invoice.tenancy.bed.room.roomNumber, bed: i.invoice.tenancy.bed.label, invoiceNo: i.invoice.invoiceNo }
          : {}),
      };
    });
  }

  private shapeOrderForPayer(o: OrderRow, payerUserId: string) {
    const property = o.items[0]?.invoice.tenancy.bed.room.property;
    return {
      id: o.id,
      reference: o.reference,
      status: o.status,
      amountTotalPaise: o.amountTotal,
      payeeVpa: o.payeeVpa,
      payeeName: property?.upiPayeeName ?? property?.name ?? '',
      upiUrl: buildUpiUrl({
        vpa: o.payeeVpa,
        payeeName: property?.upiPayeeName ?? property?.name ?? 'PG',
        amountPaise: o.amountTotal,
        reference: o.reference,
        note: `Rent ${o.reference}`,
      }),
      utr: o.utr,
      rejectReason: o.rejectReason,
      expiresAt: o.expiresAt,
      createdAt: o.createdAt,
      items: this.shapeItems(o, false, payerUserId),
    };
  }

  private shapeOrderForOwner(o: OrderRow) {
    return {
      id: o.id,
      reference: o.reference,
      status: o.status,
      amountTotalPaise: o.amountTotal,
      payeeVpa: o.payeeVpa,
      utr: o.utr,
      utrSubmittedAt: o.utrSubmittedAt,
      rejectReason: o.rejectReason,
      createdAt: o.createdAt,
      payerName: o.payer.fullName,
      payerPhone: o.payer.phone,
      items: this.shapeItems(o, true),
      payment: o.payments[0]
        ? { amountReceivedPaise: o.payments[0].amountReceived, confirmedAt: o.payments[0].confirmedAt, note: o.payments[0].note }
        : null,
    };
  }
}
