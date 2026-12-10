import { auth, createTenantLogin, createTestApp, registerOwner, resetDb, TestApp } from './helpers';

describe('Properties, rooms and beds (e2e)', () => {
  let t: TestApp;
  let owner: string;
  let ownerId: string;

  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(async () => {
    await t.app.close();
  });
  beforeEach(async () => {
    await resetDb(t.prisma);
    owner = (await registerOwner(t.app)).accessToken;
    ownerId = (await t.http().get('/api/v1/me').set(auth(owner))).body.id;
  });

  const createProperty = async (token = owner) =>
    (await t.http().post('/api/v1/owner/properties').set(auth(token)).send({ name: 'Sunrise PG', address: '12 MG Road', city: 'Bengaluru' }).expect(201)).body;

  const createRoom = async (propertyId: string, roomNumber = '101', bedCount = 3) =>
    (await t.http().post(`/api/v1/owner/properties/${propertyId}/rooms`).set(auth(owner)).send({ roomNumber, floor: 1, bedCount, rentPaise: 800000 }).expect(201)).body;

  it('creates a property with rooms and labelled beds, and counts beds', async () => {
    const p = await createProperty();
    const room = await createRoom(p.id);
    expect(room.beds.map((b: { label: string }) => b.label)).toEqual(['A', 'B', 'C']);
    expect(room.beds[0]).toMatchObject({ status: 'AVAILABLE', rentPaise: 800000, occupant: null });

    await createRoom(p.id, '102', 2);
    const list = await t.http().get('/api/v1/owner/properties').set(auth(owner)).expect(200);
    expect(list.body[0]).toMatchObject({ name: 'Sunrise PG', roomCount: 2, beds: { total: 5, AVAILABLE: 5, OCCUPIED: 0 } });

    const detail = await t.http().get(`/api/v1/owner/properties/${p.id}`).set(auth(owner)).expect(200);
    expect(detail.body.rooms.map((r: { roomNumber: string }) => r.roomNumber)).toEqual(['101', '102']);
  });

  it('rejects duplicate room numbers in the same property', async () => {
    const p = await createProperty();
    await createRoom(p.id, '101');
    await t.http().post(`/api/v1/owner/properties/${p.id}/rooms`).set(auth(owner)).send({ roomNumber: '101', bedCount: 1, rentPaise: 1 }).expect(409);
  });

  it('validates and stores the owner UPI ID', async () => {
    const p = await createProperty();
    await t.http().put(`/api/v1/owner/properties/${p.id}/upi`).set(auth(owner)).send({ upiVpa: 'not-a-upi', upiPayeeName: 'Asha' }).expect(400);
    const res = await t.http().put(`/api/v1/owner/properties/${p.id}/upi`).set(auth(owner)).send({ upiVpa: ' Asha.PG@okicici ', upiPayeeName: 'Asha PG' }).expect(200);
    expect(res.body.upiVpa).toBe('asha.pg@okicici');
  });

  it('lets owners mark beds reserved or under maintenance, but never occupied by hand', async () => {
    const p = await createProperty();
    const room = await createRoom(p.id, '101', 2);
    const [a, b] = room.beds;
    await t.http().patch(`/api/v1/owner/beds/${a.id}`).set(auth(owner)).send({ status: 'MAINTENANCE' }).expect(200);
    await t.http().patch(`/api/v1/owner/beds/${b.id}`).set(auth(owner)).send({ status: 'RESERVED', rentOverridePaise: 900000 }).expect(200);
    await t.http().patch(`/api/v1/owner/beds/${b.id}`).set(auth(owner)).send({ status: 'OCCUPIED' }).expect(400);

    const board = await t.http().get(`/api/v1/owner/beds?propertyId=${p.id}`).set(auth(owner)).expect(200);
    expect(board.body.summary).toMatchObject({ total: 2, MAINTENANCE: 1, RESERVED: 1, AVAILABLE: 0 });
    const reserved = board.body.beds.find((x: { id: string }) => x.id === b.id);
    expect(reserved).toMatchObject({ rentPaise: 900000, roomNumber: '101', propertyName: 'Sunrise PG' });

    const onlyMaint = await t.http().get('/api/v1/owner/beds?status=MAINTENANCE').set(auth(owner)).expect(200);
    expect(onlyMaint.body.beds).toHaveLength(1);
  });

  it('refuses to change the status of a bed with an active tenant', async () => {
    const p = await createProperty();
    const room = await createRoom(p.id, '101', 1);
    const { tenant } = await createTenantLogin(t, ownerId);
    await t.prisma.tenancy.create({ data: { tenantId: tenant.id, bedId: room.beds[0].id, monthlyRent: 800000n, joiningDate: new Date('2026-12-01') } });
    await t.prisma.bed.update({ where: { id: room.beds[0].id }, data: { status: 'OCCUPIED' } });

    const res = await t.http().patch(`/api/v1/owner/beds/${room.beds[0].id}`).set(auth(owner)).send({ status: 'AVAILABLE' }).expect(409);
    expect(res.body.code).toBe('BED_OCCUPIED');
    await t.http().delete(`/api/v1/owner/beds/${room.beds[0].id}`).set(auth(owner)).expect(409);
    await t.http().delete(`/api/v1/owner/properties/${p.id}`).set(auth(owner)).expect(409);

    const board = await t.http().get('/api/v1/owner/beds').set(auth(owner)).expect(200);
    expect(board.body.beds[0].occupant).toMatchObject({ fullName: 'Ravi Kumar' });
  });

  it('database allows only one active tenancy per bed', async () => {
    const p = await createProperty();
    const room = await createRoom(p.id, '101', 1);
    const one = await createTenantLogin(t, ownerId, 'one@example.com', '9000000001');
    const two = await createTenantLogin(t, ownerId, 'two@example.com', '9000000002');
    await t.prisma.tenancy.create({ data: { tenantId: one.tenant.id, bedId: room.beds[0].id, monthlyRent: 1n, joiningDate: new Date() } });
    await expect(
      t.prisma.tenancy.create({ data: { tenantId: two.tenant.id, bedId: room.beds[0].id, monthlyRent: 1n, joiningDate: new Date() } }),
    ).rejects.toThrow();
  });

  it("hides one owner's properties, rooms and beds from another owner", async () => {
    const p = await createProperty();
    const room = await createRoom(p.id);
    const other = (await registerOwner(t.app, { email: 'other@example.com', phone: '9811111111' })).accessToken;

    expect((await t.http().get('/api/v1/owner/properties').set(auth(other)).expect(200)).body).toEqual([]);
    await t.http().get(`/api/v1/owner/properties/${p.id}`).set(auth(other)).expect(404);
    await t.http().patch(`/api/v1/owner/properties/${p.id}`).set(auth(other)).send({ name: 'Hacked' }).expect(404);
    await t.http().post(`/api/v1/owner/properties/${p.id}/rooms`).set(auth(other)).send({ roomNumber: '9', bedCount: 1, rentPaise: 1 }).expect(404);
    await t.http().patch(`/api/v1/owner/rooms/${room.id}`).set(auth(other)).send({ rentPaise: 1 }).expect(404);
    await t.http().patch(`/api/v1/owner/beds/${room.beds[0].id}`).set(auth(other)).send({ status: 'MAINTENANCE' }).expect(404);
    await t.http().delete(`/api/v1/owner/beds/${room.beds[0].id}`).set(auth(other)).expect(404);
    expect((await t.http().get('/api/v1/owner/beds').set(auth(other)).expect(200)).body.beds).toEqual([]);
  });

  it('blocks tenants from owner endpoints', async () => {
    const { accessToken } = await createTenantLogin(t, ownerId);
    await t.http().get('/api/v1/owner/properties').set(auth(accessToken)).expect(403);
    await t.http().post('/api/v1/owner/properties').set(auth(accessToken)).send({ name: 'x', address: 'y', city: 'z' }).expect(403);
  });

  it('deletes unused rooms and archives empty properties', async () => {
    const p = await createProperty();
    const room = await createRoom(p.id);
    await t.http().delete(`/api/v1/owner/rooms/${room.id}`).set(auth(owner)).expect(204);
    await t.http().delete(`/api/v1/owner/properties/${p.id}`).set(auth(owner)).expect(204);
    await t.http().get(`/api/v1/owner/properties/${p.id}`).set(auth(owner)).expect(404);
    expect(await t.prisma.auditLog.count({ where: { action: { in: ['room.delete', 'property.archive'] } } })).toBe(2);
  });
});
