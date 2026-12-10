import { promises as fs } from 'fs';
import { TenantsService } from '../src/tenants/tenants.service';
import { auth, createTestApp, registerOwner, resetDb, TestApp, tokenFromLink } from './helpers';

const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(200, 1)]);
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(100, 2)]);

describe('Tenants (e2e)', () => {
  let t: TestApp;
  let owner: string;
  let propertyId: string;
  let beds: { id: string; label: string }[];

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
    const room = await t.http().post(`/api/v1/owner/properties/${propertyId}/rooms`).set(auth(owner)).send({ roomNumber: '101', bedCount: 3, rentPaise: 800000 });
    beds = room.body.beds;
  });

  const tenantBody = (over: Record<string, unknown> = {}) => ({
    fullName: 'Ravi Kumar',
    phone: '9123456780',
    email: 'ravi@example.com',
    bedId: beds[0].id,
    joiningDate: '2026-12-01',
    idLast4: '4321',
    ...over,
  });

  const addTenant = async (over: Record<string, unknown> = {}) =>
    (await t.http().post('/api/v1/owner/tenants').set(auth(owner)).send(tenantBody(over)).expect(201)).body;

  it('registers a tenant: bed occupied, invite emailed, tenant activates and signs in as TENANT', async () => {
    const tenant = await addTenant();
    expect(tenant).toMatchObject({
      fullName: 'Ravi Kumar',
      accountStatus: 'INVITED',
      idMasked: 'XXXX XXXX 4321',
      current: { roomNumber: '101', bedLabel: 'A', monthlyRentPaise: 800000, propertyName: 'Sunrise PG' },
    });
    expect(tenant.tenantCode).toMatch(/^T[A-Z2-9]{7}$/);
    const bed = await t.prisma.bed.findUniqueOrThrow({ where: { id: beds[0].id } });
    expect(bed.status).toBe('OCCUPIED');

    const invite = t.mail.outbox.find((m) => m.template === 'tenant-invite')!;
    expect(invite.to).toBe('ravi@example.com');
    const token = tokenFromLink(invite.link);

    // Invited users cannot sign in yet.
    await t.http().post('/api/v1/auth/login').send({ identifier: 'ravi@example.com', password: 'anything' }).expect(401);

    const details = await t.http().get(`/api/v1/auth/invite?token=${token}`).expect(200);
    expect(details.body).toMatchObject({ fullName: 'Ravi Kumar', propertyName: 'Sunrise PG' });

    await t.http().post('/api/v1/auth/activate').send({ token, password: 'Tenant12345', acceptPrivacyNotice: false }).expect(400);
    const session = await t.http().post('/api/v1/auth/activate').send({ token, password: 'Tenant12345', acceptPrivacyNotice: true }).expect(200);
    expect(session.body.role).toBe('TENANT');
    await t.http().post('/api/v1/auth/activate').send({ token, password: 'Tenant12345', acceptPrivacyNotice: true }).expect(400);

    const after = await t.http().get(`/api/v1/owner/tenants/${tenant.id}`).set(auth(owner)).expect(200);
    expect(after.body.accountStatus).toBe('ACTIVE');
    expect(after.body.consentAt).toBeTruthy();
    // Tenants are blocked from owner endpoints.
    await t.http().get('/api/v1/owner/tenants').set(auth(session.body.accessToken)).expect(403);
  });

  it('never accepts a full Aadhaar number', async () => {
    await t.http().post('/api/v1/owner/tenants').set(auth(owner)).send(tenantBody({ idLast4: '123412341234' })).expect(400);
    await t.http().post('/api/v1/owner/tenants').set(auth(owner)).send(tenantBody({ aadhaarNumber: '123412341234' })).expect(400);
  });

  it('rejects duplicate tenants and occupied beds without side effects', async () => {
    await addTenant();
    const dup = await t.http().post('/api/v1/owner/tenants').set(auth(owner)).send(tenantBody({ bedId: beds[1].id })).expect(409);
    expect(dup.body.code).toBe('TENANT_EXISTS');
    const taken = await t.http().post('/api/v1/owner/tenants').set(auth(owner))
      .send(tenantBody({ email: 'b@example.com', phone: '9000000002' })).expect(409);
    expect(taken.body.code).toBe('BED_NOT_AVAILABLE');
    expect(await t.prisma.user.count({ where: { role: 'TENANT' } })).toBe(1);
  });

  it('allocates a bed to only one of many concurrent registrations', async () => {
    const results = await Promise.all(
      [1, 2, 3, 4, 5].map((i) =>
        t.http().post('/api/v1/owner/tenants').set(auth(owner)).send(tenantBody({ email: `c${i}@example.com`, phone: `900000000${i}`, bedId: beds[2].id })),
      ),
    );
    expect(results.filter((r) => r.status === 201)).toHaveLength(1);
    expect(results.filter((r) => r.status === 409)).toHaveLength(4);
    expect(await t.prisma.tenancy.count({ where: { bedId: beds[2].id, status: 'ACTIVE' } })).toBe(1);
    expect(await t.prisma.user.count({ where: { role: 'TENANT' } })).toBe(1);
  });

  it('searches by name, mobile and room number, and filters by status', async () => {
    await addTenant();
    await addTenant({ fullName: 'Sneha Iyer', email: 's@example.com', phone: '9000011111', bedId: beds[1].id });
    const q = async (query: string) =>
      (await t.http().get(`/api/v1/owner/tenants?${query}`).set(auth(owner)).expect(200)).body.map((x: { fullName: string }) => x.fullName);
    expect(await q('q=sneha')).toEqual(['Sneha Iyer']);
    expect(await q('q=11111')).toEqual(['Sneha Iyer']);
    expect(await q('q=101')).toEqual(['Ravi Kumar', 'Sneha Iyer']);
    expect(await q('status=invited')).toHaveLength(2);
    expect(await q('status=active')).toHaveLength(0);
  });

  it('moves a tenant between beds and checks them out, updating availability', async () => {
    const tenant = await addTenant();
    const moved = await t.http().post(`/api/v1/owner/tenants/${tenant.id}/move`).set(auth(owner)).send({ bedId: beds[1].id }).expect(200);
    expect(moved.body.current.bedLabel).toBe('B');
    const statuses = async () =>
      Object.fromEntries((await t.prisma.bed.findMany({ orderBy: { label: 'asc' } })).map((b) => [b.label, b.status]));
    expect(await statuses()).toEqual({ A: 'AVAILABLE', B: 'OCCUPIED', C: 'AVAILABLE' });

    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/checkout`).set(auth(owner)).send({ checkoutDate: '2026-11-01' }).expect(400);
    const out = await t.http().post(`/api/v1/owner/tenants/${tenant.id}/checkout`).set(auth(owner)).send({ checkoutDate: '2027-01-31' }).expect(200);
    expect(out.body.current).toBeNull();
    expect(out.body.history[0]).toMatchObject({ status: 'ENDED', bedLabel: 'B' });
    expect(await statuses()).toEqual({ A: 'AVAILABLE', B: 'AVAILABLE', C: 'AVAILABLE' });
    const row = await t.prisma.tenant.findUniqueOrThrow({ where: { id: tenant.id } });
    expect(row.idDeleteAfter?.toISOString().slice(0, 10)).toBe('2027-05-01');

    const deact = await t.http().post(`/api/v1/owner/tenants/${tenant.id}/deactivate`).set(auth(owner)).expect(200);
    expect(deact.body.accountStatus).toBe('DEACTIVATED');
  });

  it('refuses to deactivate a tenant who still has a bed', async () => {
    const tenant = await addTenant();
    const res = await t.http().post(`/api/v1/owner/tenants/${tenant.id}/deactivate`).set(auth(owner)).expect(409);
    expect(res.body.code).toBe('STILL_CHECKED_IN');
  });

  it('stores ID images encrypted and serves them only through short-lived signed links', async () => {
    const tenant = await addTenant();
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(owner))
      .attach('file', Buffer.from('MZ fake exe'), { filename: 'aadhaar.jpg', contentType: 'image/jpeg' }).expect(400);
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/side`).set(auth(owner))
      .attach('file', JPEG, { filename: 'a.jpg', contentType: 'image/jpeg' }).expect(400);
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(owner))
      .attach('file', JPEG, { filename: 'a.jpg', contentType: 'image/jpeg' }).expect(201);
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/back`).set(auth(owner))
      .attach('file', PNG, { filename: 'b.png', contentType: 'image/png' }).expect(201);

    const row = await t.prisma.tenant.findUniqueOrThrow({ where: { id: tenant.id } });
    const onDisk = await fs.readFile(`/tmp/pg-manager-test-storage/${row.idFrontKey}`);
    expect(onDisk.includes(JPEG.subarray(0, 50))).toBe(false); // encrypted at rest

    const detail = await t.http().get(`/api/v1/owner/tenants/${tenant.id}`).set(auth(owner)).expect(200);
    expect(detail.body.idDocuments).toEqual({ front: true, back: true });
    expect(JSON.stringify(detail.body)).not.toContain(row.idFrontKey!);

    const link = await t.http().get(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(owner)).expect(200);
    const path = new URL(link.body.url).pathname;
    const file = await t.http().get(path).expect(200);
    expect(file.headers['content-type']).toBe('image/jpeg');
    expect(file.headers['cache-control']).toContain('no-store');
    expect(Buffer.compare(file.body as Buffer, JPEG)).toBe(0);

    // Tampered link is refused.
    await t.http().get(path.replace(/.$/, (c) => (c === 'A' ? 'B' : 'A'))).expect(404);
    expect(await t.prisma.auditLog.count({ where: { action: { in: ['document.upload', 'document.view_link', 'document.fetch'] } } })).toBe(4);
  });

  it('purges ID images after the retention period', async () => {
    const tenant = await addTenant();
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(owner))
      .attach('file', JPEG, { filename: 'a.jpg', contentType: 'image/jpeg' }).expect(201);
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/checkout`).set(auth(owner)).send({ checkoutDate: '2026-12-10' }).expect(200);
    const svc = t.app.get(TenantsService);
    expect(await svc.purgeExpiredIdDocuments(new Date('2027-01-01'))).toBe(0);
    const key = (await t.prisma.tenant.findUniqueOrThrow({ where: { id: tenant.id } })).idFrontKey!;
    expect(await svc.purgeExpiredIdDocuments(new Date('2027-03-15'))).toBe(1);
    expect((await t.prisma.tenant.findUniqueOrThrow({ where: { id: tenant.id } })).idFrontKey).toBeNull();
    await expect(fs.access(`/tmp/pg-manager-test-storage/${key}`)).rejects.toThrow();
  });

  it("keeps one owner's tenants and documents away from another owner", async () => {
    const tenant = await addTenant();
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(owner))
      .attach('file', JPEG, { filename: 'a.jpg', contentType: 'image/jpeg' }).expect(201);
    const other = (await registerOwner(t.app, { email: 'o2@example.com', phone: '9811111111' })).accessToken;
    expect((await t.http().get('/api/v1/owner/tenants').set(auth(other)).expect(200)).body).toEqual([]);
    await t.http().get(`/api/v1/owner/tenants/${tenant.id}`).set(auth(other)).expect(404);
    await t.http().get(`/api/v1/owner/tenants/${tenant.id}/id-documents/front`).set(auth(other)).expect(404);
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/checkout`).set(auth(other)).send({ checkoutDate: '2026-12-10' }).expect(404);
    // Another owner can't register a tenant into this owner's bed.
    await t.http().post('/api/v1/owner/tenants').set(auth(other)).send(tenantBody({ email: 'x@example.com', phone: '9000000009', bedId: beds[1].id })).expect(404);
  });

  it('resends invites only to tenants who have not activated', async () => {
    const tenant = await addTenant();
    await t.http().post(`/api/v1/owner/tenants/${tenant.id}/resend-invite`).set(auth(owner)).expect(204);
    const invites = t.mail.outbox.filter((m) => m.template === 'tenant-invite');
    expect(invites).toHaveLength(2);
    // The first link no longer works once a new one is issued.
    await t.http().get(`/api/v1/auth/invite?token=${tokenFromLink(invites[0].link)}`).expect(400);
    await t.http().get(`/api/v1/auth/invite?token=${tokenFromLink(invites[1].link)}`).expect(200);
  });
});
