import { currentPeriod } from '../src/common/period';
import { InvoicesService } from '../src/invoices/invoices.service';
import { auth, createTestApp, registerOwner, resetDb, TestApp, tokenFromLink } from './helpers';

describe('Invoices, dashboard and tenant home (e2e)', () => {
  let t: TestApp;
  let owner: string;
  let beds: { id: string }[];
  const period = currentPeriod();
  const firstOfMonth = `${period}-01`;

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
    const p = (await t.http().post('/api/v1/owner/properties').set(auth(owner)).send({ name: 'Sunrise PG', address: 'MG Road', city: 'Bengaluru', rentDueDay: 5 })).body;
    beds = (await t.http().post(`/api/v1/owner/properties/${p.id}/rooms`).set(auth(owner)).send({ roomNumber: '101', bedCount: 4, rentPaise: 800000 })).body.beds;
  });

  async function addTenant(i: number) {
    const res = await t.http().post('/api/v1/owner/tenants').set(auth(owner)).send({
      fullName: `Tenant ${i}`, phone: `900000000${i}`, email: `t${i}@example.com`, bedId: beds[i].id, joiningDate: firstOfMonth,
    }).expect(201);
    const invite = t.mail.outbox.filter((m) => m.template === 'tenant-invite').at(-1)!;
    const session = await t.http().post('/api/v1/auth/activate').send({ token: tokenFromLink(invite.link), password: 'Tenant12345', acceptPrivacyNotice: true }).expect(200);
    return { id: res.body.id as string, token: session.body.accessToken as string };
  }

  it("raises the joining month's invoice when a tenant is registered, and never duplicates it", async () => {
    const a = await addTenant(0);
    const list = await t.http().get(`/api/v1/owner/invoices?period=${period}`).set(auth(owner)).expect(200);
    expect(list.body).toHaveLength(1);
    expect(list.body[0]).toMatchObject({ tenantId: a.id, amountDuePaise: 800000, outstandingPaise: 800000, status: 'UNPAID', roomNumber: '101' });
    expect(list.body[0].invoiceNo).toMatch(new RegExp(`^INV-${period.replace('-', '')}-[A-Z2-9]{6}$`));
    expect(list.body[0].dueDate.slice(0, 10)).toBe(`${period}-05`);

    const svc = t.app.get(InvoicesService);
    expect(await svc.generateForPeriod(period)).toBe(0);
    await Promise.all([svc.generateForPeriod(period), svc.generateForPeriod(period)]);
    await t.http().post('/api/v1/owner/invoices/generate').set(auth(owner)).send({ period }).expect(200);
    expect(await t.prisma.invoice.count()).toBe(1);
  });

  it('shows the owner dashboard with beds, tenants and pending rent', async () => {
    await addTenant(0);
    await addTenant(1);
    await t.http().patch(`/api/v1/owner/beds/${beds[3].id}`).set(auth(owner)).send({ status: 'MAINTENANCE' }).expect(200);
    const res = await t.http().get('/api/v1/owner/dashboard').set(auth(owner)).expect(200);
    expect(res.body).toMatchObject({
      period,
      properties: 1,
      rooms: 1,
      beds: { total: 4, OCCUPIED: 2, AVAILABLE: 1, MAINTENANCE: 1, RESERVED: 0 },
      tenants: 2,
      collectedThisMonthPaise: 0,
      pendingPaise: 1600000,
    });
    expect(res.body.pendingTenants.map((x: { tenantName: string }) => x.tenantName).sort()).toEqual(['Tenant 0', 'Tenant 1']);
    expect(res.body.pendingTenants[0]).toMatchObject({ outstandingPaise: 800000, invoices: 1 });
  });

  it("gives tenants their own home screen and invoices, never another tenant's", async () => {
    const a = await addTenant(0);
    const b = await addTenant(1);
    const home = await t.http().get('/api/v1/tenant/home').set(auth(a.token)).expect(200);
    expect(home.body).toMatchObject({
      fullName: 'Tenant 0',
      stay: { propertyName: 'Sunrise PG', roomNumber: '101', monthlyRentPaise: 800000 },
      outstandingPaise: 800000,
      currentMonth: { period, status: 'UNPAID' },
      recentPayments: [],
    });

    const bInvoices = await t.http().get('/api/v1/tenant/invoices').set(auth(b.token)).expect(200);
    expect(bInvoices.body).toHaveLength(1);
    await t.http().get(`/api/v1/tenant/invoices/${bInvoices.body[0].id}`).set(auth(a.token)).expect(404);
    await t.http().get(`/api/v1/tenant/invoices/${bInvoices.body[0].id}`).set(auth(b.token)).expect(200);

    // Role separation both ways.
    await t.http().get('/api/v1/owner/dashboard').set(auth(a.token)).expect(403);
    await t.http().get('/api/v1/tenant/home').set(auth(owner)).expect(403);
  });

  it("keeps other owners' invoices out of the list and dashboard", async () => {
    await addTenant(0);
    const other = (await registerOwner(t.app, { email: 'o2@example.com', phone: '9811111111' })).accessToken;
    expect((await t.http().get('/api/v1/owner/invoices').set(auth(other)).expect(200)).body).toEqual([]);
    const dash = await t.http().get('/api/v1/owner/dashboard').set(auth(other)).expect(200);
    expect(dash.body).toMatchObject({ properties: 0, tenants: 0, pendingPaise: 0, pendingTenants: [] });
    const inv = await t.prisma.invoice.findFirstOrThrow();
    await t.http().post(`/api/v1/owner/invoices/${inv.id}/void`).set(auth(other)).expect(400);
    await t.http().post(`/api/v1/owner/invoices/${inv.id}/void`).set(auth(owner)).expect(204);
  });
});
