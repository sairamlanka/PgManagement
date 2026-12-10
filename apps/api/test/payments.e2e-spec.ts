import { currentPeriod } from '../src/common/period';
import { PaymentsService } from '../src/payments/payments.service';
import { auth, createTestApp, registerOwner, resetDb, TestApp, tokenFromLink } from './helpers';

type Tenant = { id: string; code: string; phone: string; token: string; name: string };

describe('Direct UPI payments (e2e)', () => {
  let t: TestApp;
  let owner: string;
  let propertyId: string;
  let beds: { id: string }[];
  let tenants: Tenant[];
  const period = currentPeriod();
  let keySeq = 0;
  const key = () => `key-${Date.now()}-${keySeq++}`;

  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(async () => {
    await t.app.close();
  });
  beforeEach(async () => {
    await resetDb(t.prisma);
    t.mail.outbox.length = 0;
    owner = (await registerOwner(t.app)).accessToken;
    propertyId = (await t.http().post('/api/v1/owner/properties').set(auth(owner)).send({ name: 'Sunrise PG', address: 'MG Road', city: 'Bengaluru' })).body.id;
    await t.http().put(`/api/v1/owner/properties/${propertyId}/upi`).set(auth(owner)).send({ upiVpa: 'asha.pg@okicici', upiPayeeName: 'Asha PG' }).expect(200);
    beds = (await t.http().post(`/api/v1/owner/properties/${propertyId}/rooms`).set(auth(owner)).send({ roomNumber: '101', bedCount: 3, rentPaise: 800000 })).body.beds;
    tenants = [];
    for (const [i, name] of ['Anil Sharma', 'Bhavna Rao', 'Chetan Das'].entries()) {
      const phone = `90000000${i}${i}`;
      const res = await t.http().post('/api/v1/owner/tenants').set(auth(owner))
        .send({ fullName: name, phone, email: `t${i}@example.com`, bedId: beds[i].id, joiningDate: `${period}-01` }).expect(201);
      const invite = t.mail.outbox.filter((m) => m.template === 'tenant-invite').at(-1)!;
      const s = await t.http().post('/api/v1/auth/activate').send({ token: tokenFromLink(invite.link), password: 'Tenant12345', acceptPrivacyNotice: true }).expect(200);
      tenants.push({ id: res.body.id, code: res.body.tenantCode, phone, token: s.body.accessToken, name });
    }
  });

  const invoiceOf = async (tn: Tenant) => (await t.http().get('/api/v1/tenant/invoices').set(auth(tn.token)).expect(200)).body[0];

  it('tenant pays own rent by UPI; it is Paid only after the owner confirms', async () => {
    const [a] = tenants;
    const inv = await invoiceOf(a);
    await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).send({ invoiceIds: [inv.id] }).expect(400); // no idempotency key
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] }).expect(201)).body;
    expect(order).toMatchObject({ status: 'CREATED', amountTotalPaise: 800000, payeeVpa: 'asha.pg@okicici' });
    const url = new URL(order.upiUrl.replace('upi://', 'https://'));
    expect(url.searchParams.get('pa')).toBe('asha.pg@okicici');
    expect(url.searchParams.get('am')).toBe('8000.00');
    expect(url.searchParams.get('tr')).toBe(order.reference);
    expect(url.searchParams.get('pn')).toBe('Asha PG');

    await t.http().post(`/api/v1/tenant/payment-orders/${order.id}/utr`).set(auth(a.token)).send({ utr: '1234' }).expect(400);
    const submitted = await t.http().post(`/api/v1/tenant/payment-orders/${order.id}/utr`).set(auth(a.token)).send({ utr: '4321 5678 9012' }).expect(200);
    expect(submitted.body.status).toBe('AWAITING_CONFIRMATION');
    // The tenant's word alone does not mark the invoice paid.
    expect((await invoiceOf(a)).status).toBe('UNPAID');

    const pending = await t.http().get('/api/v1/owner/payment-orders').set(auth(owner)).expect(200);
    expect(pending.body[0]).toMatchObject({ utr: '432156789012', payerName: 'Anil Sharma', status: 'AWAITING_CONFIRMATION' });

    const confirmed = await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);
    expect(confirmed.body.status).toBe('CONFIRMED');
    // Confirming twice changes nothing.
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);
    expect(await t.prisma.payment.count()).toBe(1);
    expect(await t.prisma.receipt.count()).toBe(1);

    expect((await invoiceOf(a)).status).toBe('PAID');
    const home = await t.http().get('/api/v1/tenant/home').set(auth(a.token)).expect(200);
    expect(home.body.outstandingPaise).toBe(0);
    expect(home.body.recentPayments[0]).toMatchObject({ amountPaise: 800000, paidBySelf: true });
    const dash = await t.http().get('/api/v1/owner/dashboard').set(auth(owner)).expect(200);
    expect(dash.body).toMatchObject({ collectedThisMonthPaise: 800000, pendingPaise: 1600000 });

    const receiptId = home.body.recentPayments[0].receiptId;
    const pdf = await t.http().get(`/api/v1/tenant/receipts/${receiptId}/pdf`).set(auth(a.token)).buffer(true).parse((res, cb) => {
      const chunks: Buffer[] = [];
      res.on('data', (c: Buffer) => chunks.push(c));
      res.on('end', () => cb(null, Buffer.concat(chunks)));
    }).expect(200);
    expect((pdf.body as Buffer).subarray(0, 5).toString()).toBe('%PDF-');
    await t.http().get(`/api/v1/tenant/receipts/${receiptId}/pdf`).set(auth(tenants[1].token)).expect(404);
    await t.http().get(`/api/v1/owner/receipts/${receiptId}/pdf`).set(auth(owner)).expect(200);
  });

  it('pays for other tenants: one UPI payment, every invoice settled, separate receipts, minimal info shared', async () => {
    const [a, b, c] = tenants;
    const byPhone = await t.http().get(`/api/v1/tenant/payees/lookup?phone=${b.phone}`).set(auth(a.token)).expect(200);
    expect(byPhone.body).toMatchObject({ displayName: 'Bhavna R.', propertyName: 'Sunrise PG', outstandingPaise: 800000 });
    expect(JSON.stringify(byPhone.body)).not.toMatch(/Rao|@example|9000000011|tenantCode/);
    const byCode = await t.http().get(`/api/v1/tenant/payees/lookup?code=${c.code.toLowerCase()}`).set(auth(a.token)).expect(200);
    expect(byCode.body.displayName).toBe('Chetan D.');
    await t.http().get('/api/v1/tenant/payees/lookup?phone=9999999999').set(auth(a.token)).expect(404);

    const own = await invoiceOf(a);
    const invoiceIds = [own.id, byPhone.body.invoices[0].id, byCode.body.invoices[0].id];
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds }).expect(201)).body;
    expect(order.amountTotalPaise).toBe(2400000);
    expect(order.items.map((i: { beneficiaryName: string }) => i.beneficiaryName).sort()).toEqual(['Anil Sharma', 'Bhavna R.', 'Chetan D.']);

    // Beneficiaries can't see the payer's order.
    await t.http().get(`/api/v1/tenant/payment-orders/${order.id}`).set(auth(b.token)).expect(404);

    await t.http().post(`/api/v1/tenant/payment-orders/${order.id}/utr`).set(auth(a.token)).send({ utr: '111122223333' }).expect(200);
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);

    for (const tn of tenants) expect((await invoiceOf(tn)).status).toBe('PAID');
    const receipts = await t.prisma.receipt.findMany();
    expect(receipts).toHaveLength(3);
    expect(new Set(receipts.map((r) => r.beneficiaryTenantId))).toEqual(new Set([a.id, b.id, c.id]));

    const aHistory = (await t.http().get('/api/v1/tenant/payments').set(auth(a.token)).expect(200)).body;
    expect(aHistory.map((h: { direction: string }) => h.direction).sort()).toEqual(['PAID_FOR_OTHER', 'PAID_FOR_OTHER', 'SELF']);
    const bHistory = (await t.http().get('/api/v1/tenant/payments').set(auth(b.token)).expect(200)).body;
    expect(bHistory).toHaveLength(1);
    expect(bHistory[0]).toMatchObject({ direction: 'PAID_FOR_ME', otherParty: 'Anil S.', utr: null });
    // B can download their own receipt, C cannot download B's.
    await t.http().get(`/api/v1/tenant/receipts/${bHistory[0].receiptId}/pdf`).set(auth(b.token)).expect(200);
    await t.http().get(`/api/v1/tenant/receipts/${bHistory[0].receiptId}/pdf`).set(auth(c.token)).expect(404);

    const ledger = (await t.http().get('/api/v1/owner/payments').set(auth(owner)).expect(200)).body;
    expect(ledger[0]).toMatchObject({ payerName: 'Anil Sharma', amountReceivedPaise: 2400000, utr: '111122223333', method: 'UPI' });
    expect(ledger[0].beneficiaries).toHaveLength(3);
  });

  it('returns the same order for a repeated Idempotency-Key and blocks a second payment for the same invoice', async () => {
    const [a, b] = tenants;
    const inv = await invoiceOf(a);
    const k = key();
    const [r1, r2] = await Promise.all([
      t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', k).send({ invoiceIds: [inv.id] }),
      t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', k).send({ invoiceIds: [inv.id] }),
    ]);
    expect(r1.body.id).toBe(r2.body.id);
    expect(await t.prisma.paymentOrder.count()).toBe(1);

    // B tries to pay A's rent at the same time: refused while A's payment is open.
    const clash = await t.http().post('/api/v1/tenant/payment-orders').set(auth(b.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] }).expect(409);
    expect(clash.body.code).toBe('INVOICE_IN_PAYMENT');

    // Once A's order is rejected, the invoice is free again.
    await t.http().post(`/api/v1/owner/payment-orders/${r1.body.id}/reject`).set(auth(owner)).send({ reason: 'No money received' }).expect(200);
    await t.http().post('/api/v1/tenant/payment-orders').set(auth(b.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] }).expect(201);
    const rejected = await t.http().get(`/api/v1/tenant/payment-orders/${r1.body.id}`).set(auth(a.token)).expect(200);
    expect(rejected.body).toMatchObject({ status: 'REJECTED', rejectReason: 'No money received' });
  });

  it('only one of many simultaneous payers gets an order for the same invoice', async () => {
    const [a, b, c] = tenants;
    const inv = await invoiceOf(a);
    const results = await Promise.all(
      [a, b, c, a, b].map((tn) => t.http().post('/api/v1/tenant/payment-orders').set(auth(tn.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] })),
    );
    expect(results.filter((r) => r.status === 201)).toHaveLength(1);
    expect(results.filter((r) => r.status === 409)).toHaveLength(4);
  });

  it('rejects a UPI reference that was already used', async () => {
    const [a, b] = tenants;
    const o1 = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: [(await invoiceOf(a)).id] })).body;
    const o2 = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(b.token)).set('Idempotency-Key', key()).send({ invoiceIds: [(await invoiceOf(b)).id] })).body;
    await t.http().post(`/api/v1/tenant/payment-orders/${o1.id}/utr`).set(auth(a.token)).send({ utr: '999988887777' }).expect(200);
    const dup = await t.http().post(`/api/v1/tenant/payment-orders/${o2.id}/utr`).set(auth(b.token)).send({ utr: '999988887777' }).expect(409);
    expect(dup.body.code).toBe('DUPLICATE_UTR');
  });

  it('applies a short payment in order and leaves the rest outstanding', async () => {
    const [a, b, c] = tenants;
    const ids = [await invoiceOf(a), await invoiceOf(b), await invoiceOf(c)].map((i) => i.id);
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: ids })).body;
    await t.http().post(`/api/v1/tenant/payment-orders/${order.id}/utr`).set(auth(a.token)).send({ utr: '555566667777' }).expect(200);
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({ amountReceivedPaise: 1200000 }).expect(200);
    const invs = await t.prisma.invoice.findMany();
    expect(invs.reduce((s, i) => s + i.amountPaid, 0n)).toBe(1200000n);
    expect(invs.map((i) => i.status).sort()).toEqual(['PAID', 'PARTIAL', 'UNPAID']);
    expect(await t.prisma.receipt.count()).toBe(2);
  });

  it('lets the owner record cash and confirm a payment without a UTR', async () => {
    const [a, b] = tenants;
    const inv = await invoiceOf(a);
    await t.http().post('/api/v1/owner/payments/offline').set(auth(owner)).send({ invoiceId: inv.id, amountPaise: 900000, method: 'CASH' }).expect(400);
    await t.http().post('/api/v1/owner/payments/offline').set(auth(owner)).send({ invoiceId: inv.id, amountPaise: 300000, method: 'CASH', note: 'Paid at office' }).expect(201);
    expect((await invoiceOf(a))).toMatchObject({ status: 'PARTIAL', outstandingPaise: 500000 });

    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(b.token)).set('Idempotency-Key', key()).send({ invoiceIds: [(await invoiceOf(b)).id] })).body;
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);
    const ledger = (await t.http().get('/api/v1/owner/payments').set(auth(owner)).expect(200)).body;
    expect(ledger.map((p: { note: string }) => p.note).sort()).toEqual(['Confirmed without UTR', 'Recorded by owner. Paid at office']);
  });

  it("stops other owners and other owners' tenants from touching these payments", async () => {
    const [a] = tenants;
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: [(await invoiceOf(a)).id] })).body;
    const other = (await registerOwner(t.app, { email: 'o2@example.com', phone: '9811111111' })).accessToken;
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(other)).send({}).expect(404);
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/reject`).set(auth(other)).send({ reason: 'x' }).expect(404);
    expect((await t.http().get('/api/v1/owner/payment-orders').set(auth(other)).expect(200)).body).toEqual([]);
    // Tenants can't confirm.
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(a.token)).send({}).expect(403);

    // A tenant of another owner can't find or pay these tenants.
    const p2 = (await t.http().post('/api/v1/owner/properties').set(auth(other)).send({ name: 'Other PG', address: 'x', city: 'y' })).body.id;
    const bed = (await t.http().post(`/api/v1/owner/properties/${p2}/rooms`).set(auth(other)).send({ roomNumber: '1', bedCount: 1, rentPaise: 100 })).body.beds[0];
    await t.http().post('/api/v1/owner/tenants').set(auth(other)).send({ fullName: 'Zed', phone: '9888888888', email: 'z@example.com', bedId: bed.id, joiningDate: `${period}-01` }).expect(201);
    const invite = t.mail.outbox.filter((m) => m.template === 'tenant-invite').at(-1)!;
    const z = (await t.http().post('/api/v1/auth/activate').send({ token: tokenFromLink(invite.link), password: 'Tenant12345', acceptPrivacyNotice: true })).body.accessToken;
    await t.http().get(`/api/v1/tenant/payees/lookup?phone=${a.phone}`).set(auth(z)).expect(404);
    const aInv = await invoiceOf(tenants[1]);
    await t.http().post('/api/v1/tenant/payment-orders').set(auth(z)).set('Idempotency-Key', key()).send({ invoiceIds: [aInv.id] }).expect(404);
  });

  it('expires orders that never got a UTR so the invoice can be paid again', async () => {
    const [a] = tenants;
    const inv = await invoiceOf(a);
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] })).body;
    const svc = t.app.get(PaymentsService);
    expect(await svc.expireStaleOrders(new Date(Date.now() + 25 * 3600_000))).toBe(1);
    expect((await t.prisma.paymentOrder.findUniqueOrThrow({ where: { id: order.id } })).status).toBe('EXPIRED');
    await t.http().post('/api/v1/tenant/payment-orders').set(auth(a.token)).set('Idempotency-Key', key()).send({ invoiceIds: [inv.id] }).expect(201);
  });
});
