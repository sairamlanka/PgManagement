import assert from 'node:assert/strict';
import { after, before, beforeEach, describe, it } from 'node:test';
import {
  activate, as, addDays, createAuthUser, currentPeriod, inviteTenant, ownerWithRoom, rejects, resetData, service,
  setupDatabase, signUpOwner, sql, teardown, todayIst,
} from './harness.js';

before(setupDatabase);
after(teardown);
beforeEach(resetData);

describe('accounts', () => {
  it('owner sign-up creates an active owner profile', async () => {
    const owner = await signUpOwner('Asha Rao', 'Asha PG');
    const me = await owner.rpc('me');
    assert.equal(me.role, 'OWNER');
    assert.equal(me.status, 'ACTIVE');
    assert.equal(me.businessName, 'Asha PG');
    assert.match(me.phone, /^\+91\d{10}$/);
  });

  it('sign-up without a valid phone is refused', async () => {
    await assert.rejects(createAuthUser('x@example.com', { full_name: 'X', phone: '12345' }));
  });
});

describe('properties, rooms and beds', () => {
  it('creates a property with rooms and lettered beds, and counts them', async () => {
    const { owner, property } = await ownerWithRoom(3, 800000);
    const detail = await owner.rpc('get_property', { p_id: property.id });
    assert.equal(detail.upiVpa, 'asha.pg@okicici');
    assert.deepEqual(detail.rooms[0].beds.map((b) => b.label), ['A', 'B', 'C']);
    assert.equal(detail.rooms[0].beds[0].rentPaise, 800000);
    const list = await owner.rpc('list_properties');
    assert.equal(list[0].roomCount, 1);
    assert.deepEqual(list[0].beds, { total: 3, AVAILABLE: 3, OCCUPIED: 0, RESERVED: 0, MAINTENANCE: 0 });
  });

  it('rejects a bad UPI ID and a duplicate room number', async () => {
    const { owner, property } = await ownerWithRoom();
    await rejects(owner.rpc('set_property_upi', { p_id: property.id, p_upi_vpa: 'not a upi' }), 400, 'INVALID_UPI');
    await rejects(owner.rpc('create_room', { p_property_id: property.id, p_room_number: '101', p_bed_count: 1, p_rent_paise: 1 }), 409, 'ROOM_EXISTS');
  });

  it('bed status: manual changes allowed, occupied beds locked', async () => {
    const { owner, beds } = await ownerWithRoom(2);
    const b = await owner.rpc('update_bed', { p_bed_id: beds[0].id, p_status: 'MAINTENANCE' });
    assert.equal(b.status, 'MAINTENANCE');
    await rejects(owner.rpc('update_bed', { p_bed_id: beds[1].id, p_status: 'OCCUPIED' }), 400, 'INVALID_STATUS');
    await inviteTenant(owner, { bedId: beds[1].id, joiningDate: todayIst() });
    await rejects(owner.rpc('update_bed', { p_bed_id: beds[1].id, p_status: 'AVAILABLE' }), 409, 'BED_OCCUPIED');
    const board = await owner.rpc('bed_board');
    assert.deepEqual(board.summary, { total: 2, AVAILABLE: 0, OCCUPIED: 1, RESERVED: 0, MAINTENANCE: 1 });
    assert.equal(board.beds.find((x) => x.status === 'OCCUPIED').occupant.fullName, 'Ravi Kumar');
  });

  it("hides one owner's properties, rooms, beds and tenants from another owner", async () => {
    const a = await ownerWithRoom(2);
    const t = await inviteTenant(a.owner, { bedId: a.beds[0].id, joiningDate: todayIst() });
    const b = await signUpOwner('Bina', 'Bina PG');
    assert.deepEqual(await b.rpc('list_properties'), []);
    assert.deepEqual(await b.rpc('list_tenants'), []);
    assert.deepEqual((await b.rpc('bed_board')).beds, []);
    await rejects(b.rpc('get_property', { p_id: a.property.id }), 404, 'NOT_FOUND');
    await rejects(b.rpc('update_property', { p_id: a.property.id, p_name: 'Mine' }), 404);
    await rejects(b.rpc('create_room', { p_property_id: a.property.id, p_room_number: '9', p_bed_count: 1, p_rent_paise: 1 }), 404);
    await rejects(b.rpc('update_bed', { p_bed_id: a.beds[1].id, p_status: 'MAINTENANCE' }), 404);
    await rejects(b.rpc('delete_room', { p_room_id: a.room.id }), 404);
    await rejects(b.rpc('get_tenant', { p_id: t.tenantId }), 404);
    await rejects(b.rpc('checkout_tenant', { p_id: t.tenantId, p_checkout_date: todayIst() }), 404);
    await rejects(b.rpc('check_new_tenant', { p_bed_id: a.beds[1].id, p_email: 'x@example.com', p_phone: '9000000001' }), 404);
    await rejects(b.rpc('id_document_view_path', { p_tenant_id: t.tenantId, p_side: 'front' }), 404);
    // Even the service path refuses a bed the owner doesn't own.
    const uid = await createAuthUser('y@example.com', { full_name: 'Y', phone: '9000000002', role: 'tenant' });
    await rejects(service.rpc('svc_create_tenant', { p_owner_id: b.id, p_user_id: uid, p_bed_id: a.beds[1].id, p_joining_date: todayIst() }), 404);
  });

  it('refuses to archive a property or delete a room with tenant history', async () => {
    const { owner, property, room, beds } = await ownerWithRoom(1);
    const t = await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst() });
    await rejects(owner.rpc('archive_property', { p_id: property.id }), 409, 'PROPERTY_OCCUPIED');
    await owner.rpc('checkout_tenant', { p_id: t.tenantId, p_checkout_date: todayIst() });
    await rejects(owner.rpc('delete_room', { p_room_id: room.id }), 409, 'ROOM_IN_USE');
    await owner.rpc('archive_property', { p_id: property.id });
    assert.deepEqual(await owner.rpc('list_properties'), []);
  });
});

describe('tenants', () => {
  it('invite: bed becomes occupied, invoice raised, tenant activates and owner is told', async () => {
    const { owner, beds } = await ownerWithRoom();
    const t = await inviteTenant(owner, { bedId: beds[0].id, joiningDate: `${currentPeriod()}-01`, name: 'Ravi Kumar' });
    const detail = await owner.rpc('get_tenant', { p_id: t.tenantId });
    assert.equal(detail.accountStatus, 'INVITED');
    assert.equal(detail.current.bedLabel, 'A');
    assert.match(detail.tenantCode, /^T[A-HJ-NP-Z2-9]{7}$/);
    const invoices = await owner.rpc('owner_invoices', { p_period: currentPeriod() });
    assert.equal(invoices.length, 1);
    assert.equal(invoices[0].amountDuePaise, 800000);

    // Before activation the tenant can't use tenant functions.
    await rejects(t.user.rpc('tenant_home'), 403);
    await rejects(t.user.rpc('activate_account', { p_accept_privacy_notice: false }), 400, 'CONSENT_REQUIRED');
    await activate(t);
    assert.equal((await owner.rpc('get_tenant', { p_id: t.tenantId })).accountStatus, 'ACTIVE');
    const inbox = await owner.rpc('my_notifications');
    assert.equal(inbox.items[0].type, 'tenant.activated');
    const home = await t.user.rpc('tenant_home');
    assert.equal(home.stay.bedLabel, 'A');
    assert.equal(home.outstandingPaise, 800000);
  });

  it('refuses a bed that is taken, and a duplicate email or phone', async () => {
    const { owner, beds } = await ownerWithRoom(2);
    const t = await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst() });
    await rejects(owner.rpc('check_new_tenant', { p_bed_id: beds[0].id, p_email: 'new@example.com', p_phone: '9000000009' }), 409, 'BED_NOT_AVAILABLE');
    await rejects(owner.rpc('check_new_tenant', { p_bed_id: beds[1].id, p_email: t.email, p_phone: '9000000009' }), 409, 'TENANT_EXISTS');
    await rejects(owner.rpc('check_new_tenant', { p_bed_id: beds[1].id, p_email: 'n@example.com', p_phone: t.phone }), 409, 'TENANT_EXISTS');
  });

  it('two invites racing for the same bed: only one wins', async () => {
    const { owner, beds } = await ownerWithRoom(1);
    const u1 = await createAuthUser('r1@example.com', { full_name: 'R1', phone: '9000000011', role: 'tenant' });
    const u2 = await createAuthUser('r2@example.com', { full_name: 'R2', phone: '9000000012', role: 'tenant' });
    const results = await Promise.allSettled([u1, u2].map((u) =>
      service.rpc('svc_create_tenant', { p_owner_id: owner.id, p_user_id: u, p_bed_id: beds[0].id, p_joining_date: todayIst() })));
    assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
    assert.equal(results.find((r) => r.status === 'rejected').reason.code, 'BED_NOT_AVAILABLE');
  });

  it('backdated join raises one prorated bill per month', async () => {
    const { owner, beds } = await ownerWithRoom(1, 900000);
    const now = currentPeriod();
    const [y, m] = now.split('-').map(Number);
    const prev = m === 1 ? `${y - 1}-12` : `${y}-${String(m - 1).padStart(2, '0')}`;
    await inviteTenant(owner, { bedId: beds[0].id, joiningDate: `${prev}-16` });
    const inv = await owner.rpc('owner_invoices');
    assert.deepEqual(inv.map((i) => i.period).sort(), [prev, now]);
    const first = inv.find((i) => i.period === prev);
    assert.ok(first.amountDuePaise < 900000 && first.amountDuePaise % 100 === 0);
    assert.equal(first.dueDate, `${prev}-16`);
  });

  it('moves, checks out and deactivates a tenant', async () => {
    const { owner, beds } = await ownerWithRoom(2);
    const t = await activate(await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst() }));
    const moved = await owner.rpc('move_tenant', { p_id: t.tenantId, p_bed_id: beds[1].id });
    assert.equal(moved.current.bedLabel, 'B');
    assert.equal((await t.user.rpc('my_notifications')).items[0].type, 'tenant.moved');
    await rejects(owner.rpc('deactivate_tenant', { p_id: t.tenantId }), 409, 'STILL_CHECKED_IN');
    await owner.rpc('checkout_tenant', { p_id: t.tenantId, p_checkout_date: todayIst() });
    const board = await owner.rpc('bed_board');
    assert.equal(board.summary.AVAILABLE, 2);

    await sql(`insert into auth.sessions (user_id) values ($1)`, [t.userId]);
    await t.user.rpc('register_device', { p_fcm_token: 'x'.repeat(30), p_platform: 'android' });
    const d = await owner.rpc('deactivate_tenant', { p_id: t.tenantId });
    assert.equal(d.accountStatus, 'DEACTIVATED');
    const { rows } = await sql(`select banned_until, (select count(*) from auth.sessions s where s.user_id = u.id) as sessions,
      (select count(*) from public.device_tokens where user_id = u.id) as devices from auth.users u where id = $1`, [t.userId]);
    assert.equal(rows[0].banned_until.toString(), 'Infinity');
    assert.equal(rows[0].sessions, 0);
    assert.equal(rows[0].devices, 0);
    await rejects(t.user.rpc('tenant_home'), 403);
    await rejects(t.user.rpc('me'), 401);
  });

  it('finds tenants by name, phone, code and status', async () => {
    const { owner, beds } = await ownerWithRoom(3);
    const a = await activate(await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst(), name: 'Anil Sharma', phone: '9811122233' }));
    await inviteTenant(owner, { bedId: beds[1].id, joiningDate: todayIst(), name: 'Bhavna Rao' });
    const names = async (args) => (await owner.rpc('list_tenants', args)).map((x) => x.fullName);
    assert.deepEqual(await names({}), ['Anil Sharma', 'Bhavna Rao']);
    assert.deepEqual(await names({ p_q: 'bhav' }), ['Bhavna Rao']);
    assert.deepEqual(await names({ p_q: '11122' }), ['Anil Sharma']);
    const code = (await owner.rpc('get_tenant', { p_id: a.tenantId })).tenantCode;
    assert.deepEqual(await names({ p_q: code.toLowerCase() }), ['Anil Sharma']);
    assert.deepEqual(await names({ p_status: 'invited' }), ['Bhavna Rao']);
    assert.deepEqual(await names({ p_status: 'active' }), ['Anil Sharma']);
  });

  it('ID documents: tenant uploads their own, owner views, only last 4 digits shown, retention after check-out', async () => {
    const { owner, beds } = await ownerWithRoom(1);
    const t = await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst() });
    await rejects(t.user.rpc('my_id_upload_target', { p_side: 'front' }), 403); // not activated yet
    await activate(t);
    await rejects(owner.rpc('my_id_upload_target', { p_side: 'front' }), 403);
    await rejects(t.user.rpc('set_my_id_last4', { p_id_last4: '123456789012' }), 400, 'INVALID_ID');
    await t.user.rpc('set_my_id_last4', { p_id_last4: '1234' });
    const target = await t.user.rpc('my_id_upload_target', { p_side: 'front' });
    assert.equal(target.folder, `${owner.id}/${t.tenantId}`);
    await rejects(service.rpc('svc_set_id_document', { p_user_id: t.userId, p_side: 'front', p_path: `other/${t.tenantId}/x.jpg` }), 400, 'INVALID_PATH');
    await service.rpc('svc_set_id_document', { p_user_id: t.userId, p_side: 'front', p_path: `${target.folder}/front-1.jpg` });
    assert.deepEqual(await t.user.rpc('my_id_document'), { idType: 'AADHAAR', idMasked: 'XXXX XXXX 1234', hasFront: true, hasBack: false });
    assert.equal(await t.user.rpc('my_id_view_path', { p_side: 'front' }), `${target.folder}/front-1.jpg`);
    const inbox = await owner.rpc('my_notifications', {});
    assert.ok(inbox.items.some((n) => n.type === 'ID_UPLOADED'));
    const detail = await owner.rpc('get_tenant', { p_id: t.tenantId });
    assert.equal(detail.idMasked, 'XXXX XXXX 1234');
    assert.deepEqual(detail.idDocuments, { front: true, back: false });
    assert.equal(await owner.rpc('id_document_view_path', { p_tenant_id: t.tenantId, p_side: 'front' }), `${target.folder}/front-1.jpg`);
    await rejects(t.user.rpc('id_document_view_path', { p_tenant_id: t.tenantId, p_side: 'front' }), 403);

    await owner.rpc('checkout_tenant', { p_id: t.tenantId, p_checkout_date: addDays(todayIst(), 0) });
    assert.deepEqual(await service.rpc('svc_expired_id_documents'), []);
    await sql(`update public.tenants set id_delete_after = now() - interval '1 day'`);
    const due = await service.rpc('svc_expired_id_documents');
    assert.deepEqual(due, [{ tenantId: t.tenantId, paths: [`${target.folder}/front-1.jpg`] }]);
    await service.rpc('svc_clear_id_documents', { p_tenant_id: t.tenantId });
    assert.deepEqual((await owner.rpc('get_tenant', { p_id: t.tenantId })).idDocuments, { front: false, back: false });
  });

  it('removes an empty bed, refuses an occupied one or one with past tenants', async () => {
    const { owner, beds } = await ownerWithRoom(3);
    await owner.rpc('delete_bed', { p_bed_id: beds[2].id });
    const t = await inviteTenant(owner, { bedId: beds[0].id, joiningDate: todayIst() });
    await rejects(owner.rpc('delete_bed', { p_bed_id: beds[0].id }), 409, 'BED_OCCUPIED');
    await owner.rpc('checkout_tenant', { p_id: t.tenantId, p_checkout_date: todayIst() });
    await rejects(owner.rpc('delete_bed', { p_bed_id: beds[0].id }), 409, 'BED_IN_USE');
    const other = await ownerWithRoom(1);
    await rejects(other.owner.rpc('delete_bed', { p_bed_id: beds[0].id }), 404);
  });
});

describe('rent maths', () => {
  it('prorates joining and check-out months to the rupee', async () => {
    const r = async (rent, period, join, out) =>
      (await sql('select private.rent_for_period($1, $2, $3, $4) as v', [rent, period, join, out])).rows[0].v;
    assert.equal(await r(800000, '2026-12', '2026-12-01', null), 800000);
    assert.equal(await r(800000, '2026-12', '2026-11-10', null), 800000);
    assert.equal(await r(800000, '2026-12', '2026-12-16', null), 412900); // 16 of 31 days, rounded to the rupee
    assert.equal(await r(800000, '2026-12', '2026-10-01', '2026-12-10'), 258100);
    assert.equal(await r(800000, '2026-12', '2027-01-01', null), 0);
    assert.equal(await r(600000, '2027-02', '2027-02-15', null), 300000); // 14 of 28 days
  });

  it('formats rupees the Indian way', async () => {
    const f = async (p) => (await sql('select private.inr($1) as v', [p])).rows[0].v;
    assert.equal(await f(800000), '₹8,000');
    assert.equal(await f(150000000), '₹15,00,000');
    assert.equal(await f(12345), '₹123.45');
  });
});
