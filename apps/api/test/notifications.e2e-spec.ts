import { Logger } from '@nestjs/common';
import { currentPeriod, todayIst } from '../src/common/period';
import { PushService } from '../src/notifications/push.service';
import { RemindersService } from '../src/notifications/reminders.service';
import { auth, createTestApp, registerOwner, resetDb, TestApp, tokenFromLink } from './helpers';

const DEVICE_A = 'fcm-token-tenant-a-0000000000000000';
const DEVICE_O = 'fcm-token-owner-00000000000000000000';

describe('Notifications (e2e)', () => {
  let t: TestApp;
  let push: PushService;
  let reminders: RemindersService;
  let owner: string;
  let ownerId: string;
  let tenants: { id: string; userId: string; token: string }[];
  const period = currentPeriod();
  let seq = 0;

  beforeAll(async () => {
    t = await createTestApp();
    push = t.app.get(PushService);
    reminders = t.app.get(RemindersService);
  });
  afterAll(async () => {
    await t.app.close();
  });
  beforeEach(async () => {
    await resetDb(t.prisma);
    t.mail.outbox.length = 0;
    push.sent.length = 0;
    owner = (await registerOwner(t.app)).accessToken;
    ownerId = (await t.prisma.user.findFirstOrThrow({ where: { role: 'OWNER' } })).id;
    const propertyId = (await t.http().post('/api/v1/owner/properties').set(auth(owner)).send({ name: 'Sunrise PG', address: 'MG Road', city: 'Bengaluru' })).body.id;
    await t.http().put(`/api/v1/owner/properties/${propertyId}/upi`).set(auth(owner)).send({ upiVpa: 'asha.pg@okicici', upiPayeeName: 'Asha PG' }).expect(200);
    const beds = (await t.http().post(`/api/v1/owner/properties/${propertyId}/rooms`).set(auth(owner)).send({ roomNumber: '101', bedCount: 3, rentPaise: 800000 })).body.beds;
    tenants = [];
    for (const [i, name] of ['Anil Sharma', 'Bhavna Rao'].entries()) {
      const res = await t.http().post('/api/v1/owner/tenants').set(auth(owner))
        .send({ fullName: name, phone: `90000000${i}${i}`, email: `t${i}@example.com`, bedId: beds[i].id, joiningDate: `${period}-01` }).expect(201);
      const invite = t.mail.outbox.filter((m) => m.template === 'tenant-invite').at(-1)!;
      const s = await t.http().post('/api/v1/auth/activate').send({ token: tokenFromLink(invite.link), password: 'Tenant12345', acceptPrivacyNotice: true }).expect(200);
      const user = await t.prisma.tenant.findUniqueOrThrow({ where: { id: res.body.id } });
      tenants.push({ id: res.body.id, userId: user.userId, token: s.body.accessToken });
    }
  });

  const inbox = async (token: string) => (await t.http().get('/api/v1/notifications').set(auth(token)).expect(200)).body;

  async function payAndSubmit(token: string, invoiceIds: string[], utr: string) {
    const order = (await t.http().post('/api/v1/tenant/payment-orders').set(auth(token)).set('Idempotency-Key', `key-${Date.now()}-${seq++}`).send({ invoiceIds }).expect(201)).body;
    await t.http().post(`/api/v1/tenant/payment-orders/${order.id}/utr`).set(auth(token)).send({ utr }).expect(200);
    return order;
  }

  it('tenant gets a rent notice; owner hears when a tenant activates', async () => {
    const [a] = tenants;
    const box = await inbox(a.token);
    expect(box.unread).toBe(1);
    expect(box.items[0]).toMatchObject({ type: 'invoice.generated', read: false });
    expect(box.items[0].body).toMatch(/^₹8,000 is due on \d+ \w{3} at Sunrise PG\.$/);

    const ownerBox = await inbox(owner);
    expect(ownerBox.items.map((n: { type: string }) => n.type)).toEqual(['tenant.activated', 'tenant.activated']);

    await t.http().post(`/api/v1/notifications/${box.items[0].id}/read`).set(auth(a.token)).expect(204);
    expect((await t.http().get('/api/v1/notifications/unread-count').set(auth(a.token)).expect(200)).body).toEqual({ unread: 0 });
    await t.http().post('/api/v1/notifications/read-all').set(auth(owner)).expect(204);
    expect((await inbox(owner)).unread).toBe(0);
  });

  it('nobody can read or mark another user\'s notifications', async () => {
    const [a, b] = tenants;
    const mine = (await inbox(a.token)).items[0];
    await t.http().post(`/api/v1/notifications/${mine.id}/read`).set(auth(b.token)).expect(404);
    await t.http().post(`/api/v1/notifications/${mine.id}/read`).set(auth(owner)).expect(404);
    expect((await inbox(b.token)).items.every((n: { id: string }) => n.id !== mine.id)).toBe(true);
    expect((await inbox(a.token)).unread).toBe(1);
  });

  it('pushes the UPI payment flow to owner and tenants, with no UTR in any message', async () => {
    const [a, b] = tenants;
    await t.http().post('/api/v1/devices').set(auth(a.token)).send({ fcmToken: DEVICE_A, platform: 'android' }).expect(204);
    await t.http().post('/api/v1/devices').set(auth(owner)).send({ fcmToken: DEVICE_O, platform: 'ios' }).expect(204);
    const invA = (await t.http().get('/api/v1/tenant/invoices').set(auth(a.token))).body[0];
    const invB = (await t.http().get('/api/v1/tenant/invoices').set(auth(b.token))).body[0];

    // A pays for themself and for B.
    const order = await payAndSubmit(a.token, [invA.id, invB.id], '432156789012');
    const toOwner = push.sent.filter((p) => p.token === DEVICE_O);
    expect(toOwner).toHaveLength(1);
    expect(toOwner[0].message).toMatchObject({ title: 'Payment to confirm', data: { type: 'payment.awaiting_confirmation', orderId: order.id } });
    expect(toOwner[0].message.body).toBe('Anil S. says they paid ₹16,000 by UPI. Check your bank app, then confirm it.');

    t.mail.outbox.length = 0;
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);
    expect(push.sent.filter((p) => p.token === DEVICE_A).at(-1)!.message.title).toBe('Payment confirmed');
    const bInbox = await inbox(b.token);
    expect(bInbox.items[0]).toMatchObject({ type: 'payment.confirmed', title: 'Your rent was paid' });
    expect(bInbox.items[0].body).toContain('Anil S. paid your rent');
    expect(t.mail.outbox.map((m) => m.to).sort()).toEqual(['t0@example.com', 't1@example.com']);

    // Confirming again does not notify again.
    const before = push.sent.length;
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/confirm`).set(auth(owner)).send({}).expect(200);
    expect(push.sent.length).toBe(before);

    const everything = JSON.stringify([push.sent, t.mail.outbox, await t.prisma.notification.findMany()]);
    expect(everything).not.toContain('432156789012');
  });

  it('tells the payer when the owner rejects a payment', async () => {
    const [a] = tenants;
    const inv = (await t.http().get('/api/v1/tenant/invoices').set(auth(a.token))).body[0];
    const order = await payAndSubmit(a.token, [inv.id], '111122223333');
    await t.http().post(`/api/v1/owner/payment-orders/${order.id}/reject`).set(auth(owner)).send({ reason: 'Not in my bank statement' }).expect(200);
    const n = (await inbox(a.token)).items[0];
    expect(n).toMatchObject({ type: 'payment.rejected', title: 'Payment not confirmed' });
    expect(n.body).toContain('Not in my bank statement');
  });

  it('sends each rent reminder once, and skips rent already waiting for confirmation', async () => {
    const [a, b] = tenants;
    const today = todayIst();
    await t.prisma.invoice.updateMany({ data: { dueDate: new Date(today.getTime() + 2 * 86_400_000) } });
    expect(await reminders.sendDueReminders()).toBe(2);
    expect(await reminders.sendDueReminders()).toBe(0);
    expect((await inbox(a.token)).items[0].type).toBe('invoice.due_soon');

    // Now overdue; B has paid and is waiting on the owner, so only A is reminded.
    await t.prisma.invoice.updateMany({ data: { dueDate: new Date(today.getTime() - 2 * 86_400_000) } });
    const invB = (await t.http().get('/api/v1/tenant/invoices').set(auth(b.token))).body[0];
    await payAndSubmit(b.token, [invB.id], '999988887777');
    t.mail.outbox.length = 0;
    expect(await reminders.sendDueReminders()).toBe(1);
    expect((await inbox(a.token)).items[0]).toMatchObject({ type: 'invoice.overdue' });
    expect(t.mail.outbox.map((m) => m.to)).toEqual(['t0@example.com']);
  });

  it('nudges the owner once a day about payments left unconfirmed', async () => {
    const [a] = tenants;
    const inv = (await t.http().get('/api/v1/tenant/invoices').set(auth(a.token))).body[0];
    await payAndSubmit(a.token, [inv.id], '123412341234');
    expect(await reminders.sendOwnerPendingReminders()).toBe(0); // too fresh
    await t.prisma.paymentOrder.updateMany({ data: { utrSubmittedAt: new Date(Date.now() - 13 * 3600_000) } });
    expect(await reminders.sendOwnerPendingReminders()).toBe(1);
    expect(await reminders.sendOwnerPendingReminders()).toBe(0);
    expect((await inbox(owner)).items[0]).toMatchObject({ type: 'payments.pending_reminder', title: '1 payment waiting for you' });
  });

  it('moves a device token to whoever signs in on it, and drops tokens of deactivated tenants', async () => {
    const [a, b] = tenants;
    await t.http().post('/api/v1/devices').set(auth(a.token)).send({ fcmToken: DEVICE_A, platform: 'android' }).expect(204);
    await t.http().post('/api/v1/devices').set(auth(b.token)).send({ fcmToken: DEVICE_A, platform: 'android' }).expect(204);
    expect((await t.prisma.deviceToken.findUniqueOrThrow({ where: { fcmToken: DEVICE_A } })).userId).toBe(b.userId);
    await t.http().post('/api/v1/devices').set(auth(a.token)).send({ fcmToken: 'short', platform: 'android' }).expect(400);
    await t.http().delete('/api/v1/devices').set(auth(a.token)).send({ fcmToken: DEVICE_A }).expect(204);
    expect(await t.prisma.deviceToken.count()).toBe(1); // A can't remove B's device

    await t.http().post(`/api/v1/owner/tenants/${b.id}/checkout`).set(auth(owner)).send({ checkoutDate: `${period}-20` }).expect(200);
    expect((await inbox(b.token)).items[0].type).toBe('tenant.checked_out');
    await t.http().post(`/api/v1/owner/tenants/${b.id}/deactivate`).set(auth(owner)).expect(200);
    expect(await t.prisma.deviceToken.count()).toBe(0);
  });

  it('access log records the route pattern, never the real path or query', async () => {
    process.env.ACCESS_LOG = 'true';
    const spy = jest.spyOn(Logger.prototype, 'log').mockImplementation(() => undefined);
    try {
      await t.http().get('/api/v1/files/SECRETKEYabcdefghijklmnop.123.sig?x=9876543210').expect(404);
      await t.http().get('/api/v1/notifications?before=2026-01-01T00:00:00Z').set(auth(owner)).expect(200);
      await new Promise((r) => setImmediate(r));
      const lines = spy.mock.calls.map((c) => String(c[0])).filter((l) => /^(GET|POST) /.test(l));
      expect(lines.some((l) => l.includes('/files/:token 404'))).toBe(true);
      expect(lines.some((l) => l.includes('/notifications 200'))).toBe(true);
      const all = lines.join('\n');
      expect(all).not.toContain('SECRETKEY');
      expect(all).not.toContain('9876543210');
      expect(all).not.toContain('2026-01-01');
    } finally {
      spy.mockRestore();
      process.env.ACCESS_LOG = 'false';
    }
  });
});
