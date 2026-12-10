// Sweeps every table and function, so a new one can't ship without the right protection.
import assert from 'node:assert/strict';
import { after, before, describe, it } from 'node:test';
import { DB_URL, activate, as, inviteTenant, ownerWithRoom, queryAs, RpcError, resetData, setupDatabase, sql, teardown, todayIst } from './harness.js';
import pg from 'pg';

let owner;
let tenant;
let functions;

// Callable by any signed-in user (they act only on the caller's own data).
const ANY_USER = new Set([
  'me', 'activate_account', 'my_notifications', 'unread_notification_count', 'mark_notification_read',
  'mark_all_notifications_read', 'register_device', 'remove_device', 'receipt_details',
]);
const TENANT_ONLY = new Set([
  'tenant_home', 'tenant_invoices', 'lookup_payee', 'create_payment_order', 'payment_order', 'my_payment_orders',
  'submit_utr', 'cancel_payment_order', 'tenant_payment_history', 'my_id_document', 'set_my_id_last4',
  'my_id_upload_target', 'my_id_view_path',
]);

before(async () => {
  await setupDatabase();
  await resetData();
  const base = await ownerWithRoom(1);
  owner = base.owner;
  tenant = await activate(await inviteTenant(owner, { bedId: base.beds[0].id, joiningDate: todayIst() }));
  const { rows } = await sql(`
    select p.proname as name, p.pronargs as nargs, pg_get_function_identity_arguments(p.oid) as args, p.prosecdef as definer,
           array_to_string(p.proconfig, ',') as config
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'`);
  functions = rows;
});
after(teardown);

async function callAs(role, userId, f) {
  const nulls = Array.from({ length: f.nargs }, () => 'null').join(', ');
  const client = new pg.Client({ connectionString: DB_URL });
  await client.connect();
  try {
    await client.query('begin');
    await client.query(`select set_config('role', $1, true), set_config('request.jwt.claims', $2, true)`,
      [role, JSON.stringify({ sub: userId, role })]);
    await client.query(`select public.${f.name}(${nulls})`);
    return null;
  } catch (e) {
    return new RpcError(e);
  } finally {
    await client.query('rollback').catch(() => {});
    await client.end();
  }
}

describe('security sweep', () => {
  it('finds the functions', () => {
    assert.ok(functions.length > 50);
  });

  it('every function runs with a fixed search_path', () => {
    const loose = functions.filter((f) => f.definer && !/search_path=/.test(f.config ?? '')).map((f) => f.name);
    assert.deepEqual(loose, []);
  });

  it('signed-out callers can run nothing', async () => {
    const open = [];
    for (const f of functions) {
      const e = await callAs('anon', null, f);
      if (!e || e.pgCode !== '42501') open.push(`${f.name}: ${e?.pgCode ?? 'ran'}`);
    }
    assert.deepEqual(open, []);
  });

  it('app users cannot call service functions', async () => {
    const open = [];
    for (const f of functions.filter((x) => x.name.startsWith('svc_'))) {
      const e = await callAs('authenticated', owner.id, f);
      if (!e || e.pgCode !== '42501') open.push(f.name);
    }
    assert.deepEqual(open, []);
  });

  it('tenants are refused every owner function, owners every tenant function', async () => {
    const wrong = [];
    for (const f of functions.filter((x) => !x.name.startsWith('svc_') && !ANY_USER.has(x.name))) {
      const caller = TENANT_ONLY.has(f.name) ? owner.id : tenant.userId;
      const e = await callAs('authenticated', caller, f);
      if (!e || e.status !== 403) wrong.push(`${f.name} -> ${e ? `${e.status} ${e.code}` : 'ran'}`);
    }
    assert.deepEqual(wrong, []);
  });

  it('app users cannot read or write any table directly', async () => {
    const { rows } = await sql(`select tablename from pg_tables where schemaname = 'public'`);
    const open = [];
    for (const { tablename } of rows) {
      try {
        await queryAs(owner.id, `select * from public.${tablename} limit 1`);
        open.push(`select ${tablename}`);
      } catch (e) {
        if (e.pgCode !== '42501') open.push(`${tablename}: ${e.pgCode}`);
      }
    }
    for (const t of ['invoices', 'payment_orders', 'profiles']) {
      try {
        await queryAs(tenant.userId, `update public.${t} set id = id`);
        open.push(`update ${t}`);
      } catch (e) {
        if (e.pgCode !== '42501') open.push(`update ${t}: ${e.pgCode}`);
      }
    }
    assert.deepEqual(open, []);
  });

  it('row level security is on for every table', async () => {
    const { rows } = await sql(`select relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity`);
    assert.deepEqual(rows, []);
  });

  it('internal helpers are not callable by app users', async () => {
    await assert.rejects(queryAs(owner.id, `select private.generate_invoices('2026-12')`), (e) => e.pgCode === '42501');
  });

  it('a tenant cannot make themselves an owner by editing their profile', async () => {
    await assert.rejects(queryAs(tenant.userId, `update public.profiles set role = 'OWNER'`), (e) => e.pgCode === '42501');
    assert.equal((await as(tenant.userId).rpc('me')).role, 'TENANT');
  });
});
