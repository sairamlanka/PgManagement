import assert from 'node:assert/strict';
import { after, before, beforeEach, describe, it } from 'node:test';
import {
  activate, addDays, currentPeriod, inviteTenant, ownerWithRoom, rejects, resetData, setupDatabase, signUpOwner, sql,
  teardown, todayIst,
} from './harness.js';

before(setupDatabase);
after(teardown);

let ctx;
let keySeq = 0;
const key = () => `key-${Date.now()}-${keySeq++}`;

beforeEach(async () => {
  await resetData();
  const base = await ownerWithRoom(3, 800000);
  const tenants = [];
  for (const [i, name] of ['Anil Sharma', 'Bhavna Rao', 'Chetan Das'].entries()) {
    tenants.push(await activate(await inviteTenant(base.owner, { bedId: base.beds[i].id, joiningDate: `${currentPeriod()}-01`, name })));
  }
  ctx = { ...base, tenants };
});

const invoiceOf = async (t) => (await t.user.rpc('tenant_invoices'))[0];
const pay = async (t, invoiceIds, k = key()) => t.user.rpc('create_payment_order', { p_invoice_ids: invoiceIds, p_idempotency_key: k });

describe('direct UPI payments', () => {
  it('own rent: UPI link to the owner, Paid only after the owner confirms', async () => {
    const { owner, tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    await rejects(a.user.rpc('create_payment_order', { p_invoice_ids: [inv.id], p_idempotency_key: 'x' }), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    const order = await pay(a, [inv.id]);
    assert.equal(order.status, 'CREATED');
    assert.equal(order.amountTotalPaise, 800000);
    const url = new URL(order.upiUrl.replace('upi://', 'https://'));
    assert.equal(url.searchParams.get('pa'), 'asha.pg@okicici');
    assert.equal(url.searchParams.get('pn'), 'Asha PG');
    assert.equal(url.searchParams.get('am'), '8000.00');
    assert.equal(url.searchParams.get('cu'), 'INR');
    assert.equal(url.searchParams.get('tr'), order.reference);
    assert.ok(!order.upiUrl.includes('+'));

    await rejects(a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '1234' }), 400, 'INVALID_UTR');
    const sub = await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '4321 5678 9012' });
    assert.equal(sub.status, 'AWAITING_CONFIRMATION');
    assert.equal((await invoiceOf(a)).status, 'UNPAID'); // the tenant's word alone isn't enough

    const pending = await owner.rpc('owner_payment_orders');
    assert.equal(pending[0].utr, '432156789012');
    assert.equal(pending[0].payerName, 'Anil Sharma');
    assert.equal((await owner.rpc('my_notifications')).items[0].body, 'Anil S. says they paid ₹8,000 by UPI. Check your bank app, then confirm it.');

    const confirmed = await owner.rpc('confirm_payment', { p_order_id: order.id });
    assert.equal(confirmed.status, 'CONFIRMED');
    await owner.rpc('confirm_payment', { p_order_id: order.id }); // twice is a no-op
    assert.equal((await sql('select count(*) as n from public.payments')).rows[0].n, 1);
    assert.equal((await sql('select count(*) as n from public.receipts')).rows[0].n, 1);
    assert.equal((await invoiceOf(a)).status, 'PAID');

    const home = await a.user.rpc('tenant_home');
    assert.equal(home.outstandingPaise, 0);
    assert.equal(home.recentPayments[0].paidBySelf, true);
    const dash = await owner.rpc('owner_dashboard');
    assert.equal(dash.collectedThisMonthPaise, 800000);
    assert.equal(dash.pendingPaise, 1600000);
    assert.equal(dash.pendingTenants.length, 2);

    const receipt = await a.user.rpc('receipt_details', { p_id: home.recentPayments[0].receiptId });
    assert.equal(receipt.amountPaise, 800000);
    assert.equal(receipt.utr, '432156789012');
    assert.equal(receipt.paidBy, null);
    await rejects(ctx.tenants[1].user.rpc('receipt_details', { p_id: home.recentPayments[0].receiptId }), 404);
  });

  it('pays for other tenants: one payment, separate receipts, minimal info shared', async () => {
    const { owner, tenants: [a, b, c] } = ctx;
    const code = (await c.user.rpc('me')).tenantCode;
    const byPhone = await a.user.rpc('lookup_payee', { p_phone: b.phone });
    assert.deepEqual(Object.keys(byPhone).sort(), ['displayName', 'invoices', 'outstandingPaise', 'propertyName']);
    assert.equal(byPhone.displayName, 'Bhavna R.');
    const byCode = await a.user.rpc('lookup_payee', { p_code: code.toLowerCase() });
    assert.equal(byCode.displayName, 'Chetan D.');
    await rejects(a.user.rpc('lookup_payee', { p_phone: a.phone }), 404, 'PAYEE_NOT_FOUND');

    const ids = [(await invoiceOf(a)).id, byPhone.invoices[0].id, byCode.invoices[0].id];
    const order = await pay(a, ids);
    assert.equal(order.amountTotalPaise, 2400000);
    const others = order.items.filter((i) => !i.isSelf).map((i) => i.beneficiaryName).sort();
    assert.deepEqual(others, ['Bhavna R.', 'Chetan D.']);
    assert.ok(order.items.every((i) => i.room === undefined));

    await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '111122223333' });
    // B can't pay her own rent while A's payment waits for the owner.
    await rejects(pay(b, [byPhone.invoices[0].id]), 409, 'INVOICE_IN_PAYMENT');
    await owner.rpc('confirm_payment', { p_order_id: order.id });

    for (const t of [a, b, c]) assert.equal((await invoiceOf(t)).status, 'PAID');
    const bHistory = await b.user.rpc('tenant_payment_history');
    assert.equal(bHistory[0].direction, 'PAID_FOR_ME');
    assert.equal(bHistory[0].otherParty, 'Anil S.');
    assert.equal(bHistory[0].utr, null); // the UTR stays with the payer
    const aHistory = await a.user.rpc('tenant_payment_history');
    assert.deepEqual(aHistory.map((h) => h.direction).sort(), ['PAID_FOR_OTHER', 'PAID_FOR_OTHER', 'SELF']);
    const bInbox = await b.user.rpc('my_notifications');
    assert.equal(bInbox.items[0].title, 'Your rent was paid');
    assert.match(bInbox.items[0].body, /^Anil S\. paid your rent for \w{3} \d{4}\./);

    const ledger = await owner.rpc('owner_ledger');
    assert.equal(ledger[0].payerName, 'Anil Sharma');
    assert.equal(ledger[0].beneficiaries.length, 3);
  });

  it('a double tap with the same key returns the same order, even at the same moment', async () => {
    const { tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    const k = key();
    const [o1, o2] = await Promise.all([pay(a, [inv.id], k), pay(a, [inv.id], k)]);
    assert.equal(o1.id, o2.id);
    assert.equal((await sql('select count(*) as n from public.payment_orders')).rows[0].n, 1);
    await rejects(pay(a, [inv.id]), 409, 'INVOICE_IN_PAYMENT');
  });

  it('one UTR cannot be claimed twice', async () => {
    const { tenants: [a, b] } = ctx;
    const o1 = await pay(a, [(await invoiceOf(a)).id]);
    const o2 = await pay(b, [(await invoiceOf(b)).id]);
    await a.user.rpc('submit_utr', { p_order_id: o1.id, p_utr: '999988887777' });
    await rejects(b.user.rpc('submit_utr', { p_order_id: o2.id, p_utr: '999988887777' }), 409, 'DUPLICATE_UTR');
  });

  it('short payment is applied in order and the rest stays due', async () => {
    const { owner, tenants: [a, b] } = ctx;
    const order = await pay(a, [(await invoiceOf(a)).id, (await invoiceOf(b)).id]);
    await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '123412341234' });
    await owner.rpc('confirm_payment', { p_order_id: order.id, p_amount_received_paise: 1000000 });
    const statuses = [(await invoiceOf(a)).status, (await invoiceOf(b)).status].sort();
    assert.deepEqual(statuses, ['PAID', 'PARTIAL']);
    assert.equal((await owner.rpc('owner_dashboard')).pendingPaise, 600000 + 800000);
  });

  it('owner rejects; the tenant is told why and can pay again', async () => {
    const { owner, tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    const order = await pay(a, [inv.id]);
    await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '555566667777' });
    await rejects(owner.rpc('reject_payment', { p_order_id: order.id, p_reason: ' ' }), 400, 'REASON_REQUIRED');
    await owner.rpc('reject_payment', { p_order_id: order.id, p_reason: 'Not in my bank statement' });
    await rejects(owner.rpc('confirm_payment', { p_order_id: order.id }), 409, 'ORDER_REJECTED');
    const n = (await a.user.rpc('my_notifications')).items[0];
    assert.equal(n.type, 'payment.rejected');
    assert.match(n.body, /Not in my bank statement/);
    assert.equal((await pay(a, [inv.id])).status, 'CREATED');
  });

  it('owner records cash; overpaying is refused', async () => {
    const { owner, tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    await rejects(owner.rpc('record_offline_payment', { p_invoice_id: inv.id, p_amount_paise: 900000, p_method: 'CASH' }), 400, 'AMOUNT_TOO_HIGH');
    const r = await owner.rpc('record_offline_payment', { p_invoice_id: inv.id, p_amount_paise: 800000, p_method: 'CASH', p_note: 'Paid at desk' });
    assert.ok(r.receiptId);
    assert.equal((await invoiceOf(a)).status, 'PAID');
    assert.match((await a.user.rpc('my_notifications')).items[0].body, /recorded ₹8,000 in cash/);
    const ledger = await owner.rpc('owner_ledger', { p_from: todayIst(), p_to: todayIst() });
    assert.equal(ledger[0].method, 'CASH');
    assert.equal(ledger[0].note, 'Recorded by owner. Paid at desk');
  });

  it("stops other owners and other owners' tenants from touching these payments", async () => {
    const { owner, tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    const order = await pay(a, [inv.id]);
    const other = await ownerWithRoom(1);
    const outsider = await activate(await inviteTenant(other.owner, { bedId: other.beds[0].id, joiningDate: todayIst() }));
    await rejects(other.owner.rpc('confirm_payment', { p_order_id: order.id }), 404);
    await rejects(other.owner.rpc('reject_payment', { p_order_id: order.id, p_reason: 'x' }), 404);
    await rejects(other.owner.rpc('record_offline_payment', { p_invoice_id: inv.id, p_amount_paise: 100, p_method: 'CASH' }), 404);
    await rejects(outsider.user.rpc('create_payment_order', { p_invoice_ids: [inv.id], p_idempotency_key: key() }), 404);
    await rejects(outsider.user.rpc('lookup_payee', { p_phone: a.phone }), 404, 'PAYEE_NOT_FOUND');
    await rejects(outsider.user.rpc('payment_order', { p_id: order.id }), 404);
    await rejects(outsider.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '123456789012' }), 404);
    assert.deepEqual(await other.owner.rpc('owner_payment_orders'), []);
    assert.deepEqual(await other.owner.rpc('owner_ledger'), []);
    // The owner can't act as a payer.
    await rejects(owner.rpc('create_payment_order', { p_invoice_ids: [inv.id], p_idempotency_key: key() }), 403);
  });

  it('stale unsubmitted orders expire and free the bill', async () => {
    const { tenants: [a] } = ctx;
    const inv = await invoiceOf(a);
    await pay(a, [inv.id]);
    await sql(`update public.payment_orders set expires_at = now() - interval '1 minute'`);
    assert.equal((await sql('select private.expire_stale_orders() as n')).rows[0].n, 1);
    assert.equal((await pay(a, [inv.id])).status, 'CREATED');
  });

  it('owner without a UPI ID: tenants are told', async () => {
    const owner = await signUpOwner();
    const p = await owner.rpc('create_property', { p_name: 'No UPI PG', p_address: 'x', p_city: 'y' });
    const room = await owner.rpc('create_room', { p_property_id: p.id, p_room_number: '1', p_bed_count: 1, p_rent_paise: 500000 });
    const t = await activate(await inviteTenant(owner, { bedId: room.beds[0].id, joiningDate: todayIst() }));
    await rejects(pay(t, [(await invoiceOf(t)).id]), 400, 'UPI_NOT_SET');
  });
});

describe('reminders', () => {
  it('each reminder once; rent waiting for confirmation is skipped', async () => {
    const { tenants: [a, b] } = ctx;
    await sql(`update public.invoices set due_date = $1`, [addDays(todayIst(), 2)]);
    const run = async () => (await sql('select private.send_due_reminders() as n')).rows[0].n;
    assert.equal(await run(), 3);
    assert.equal(await run(), 0);
    assert.equal((await a.user.rpc('my_notifications')).items[0].type, 'invoice.due_soon');

    await sql(`update public.invoices set due_date = $1`, [addDays(todayIst(), -2)]);
    const order = await pay(b, [(await invoiceOf(b)).id]);
    await b.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '246824682468' });
    assert.equal(await run(), 2);
    assert.equal((await a.user.rpc('my_notifications')).items[0].type, 'invoice.overdue');
    assert.equal((await b.user.rpc('my_notifications')).items.filter((n) => n.type === 'invoice.overdue').length, 0);
  });

  it('nudges the owner once a day about unconfirmed payments', async () => {
    const { owner, tenants: [a] } = ctx;
    const order = await pay(a, [(await invoiceOf(a)).id]);
    await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '135713571357' });
    const run = async () => (await sql('select private.send_owner_pending_reminders() as n')).rows[0].n;
    assert.equal(await run(), 0);
    await sql(`update public.payment_orders set utr_submitted_at = now() - interval '13 hours'`);
    assert.equal(await run(), 1);
    assert.equal(await run(), 0);
    assert.equal((await owner.rpc('my_notifications')).items[0].title, '1 payment waiting for you');
  });

  it('notifications never contain a UTR', async () => {
    const { owner, tenants: [a] } = ctx;
    const order = await pay(a, [(await invoiceOf(a)).id]);
    await a.user.rpc('submit_utr', { p_order_id: order.id, p_utr: '864286428642' });
    await owner.rpc('confirm_payment', { p_order_id: order.id });
    const { rows } = await sql('select title, body, data from public.notifications');
    assert.ok(!JSON.stringify(rows).includes('864286428642'));
  });
});
