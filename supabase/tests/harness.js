// Test harness: runs the migrations on a plain PostgreSQL database (with a small stand-in for Supabase's auth
// schema) and calls the functions the way the Supabase API does: as the "authenticated" role with the user's
// JWT claims, or as "service_role" for Edge Functions.
import { execFileSync } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const here = dirname(fileURLToPath(import.meta.url));
const ADMIN_URL = process.env.ADMIN_DATABASE_URL ?? 'postgresql://postgres@localhost:5432/postgres';
const DB = process.env.TEST_DB ?? 'pg_manager_supabase_test';
export const DB_URL = ADMIN_URL.replace(/\/[^/]*$/, `/${DB}`);

// Bigint columns come back as numbers in JSON; keep plain numbers for counts too.
pg.types.setTypeParser(20, (v) => Number(v));

let pool;

export async function setupDatabase() {
  const admin = new pg.Client({ connectionString: ADMIN_URL });
  await admin.connect();
  await admin.query(`drop database if exists ${DB} with (force)`);
  await admin.query(`create database ${DB}`);
  await admin.end();
  const files = [join(here, 'supabase-stub.sql'), ...readdirSync(join(here, '../migrations')).sort().map((f) => join(here, '../migrations', f))];
  for (const f of files) {
    execFileSync('psql', [DB_URL, '-v', 'ON_ERROR_STOP=1', '-q', '-f', f], { stdio: ['ignore', 'ignore', 'inherit'] });
  }
  pool = new pg.Pool({ connectionString: DB_URL, max: 10 });
  return pool;
}

export async function teardown() {
  await pool?.end();
}

export async function resetData() {
  const { rows } = await pool.query(`select tablename from pg_tables where schemaname = 'public'`);
  await pool.query(`truncate ${rows.map((r) => `public."${r.tablename}"`).join(', ')}, auth.sessions, auth.users cascade`);
}

export const sql = (text, params) => pool.query(text, params);

/** An error raised by a function, shaped like what the app gets from PostgREST. */
export class RpcError extends Error {
  constructor(e) {
    super(e.message);
    this.status = /^PT\d{3}$/.test(e.code) ? Number(e.code.slice(2)) : e.code === '42501' ? 403 : 500;
    this.code = e.hint ?? e.code;
    this.pgCode = e.code;
  }
}

async function call(role, claims, fn, args = {}) {
  const client = await pool.connect();
  try {
    await client.query('begin');
    await client.query(`select set_config('role', $1, true), set_config('request.jwt.claims', $2, true)`, [role, JSON.stringify(claims)]);
    const names = Object.keys(args);
    const list = names.map((n, i) => `${n} => $${i + 1}`).join(', ');
    const { rows } = await client.query(`select public.${fn}(${list}) as r`, names.map((n) => args[n]));
    await client.query('commit');
    return rows[0].r;
  } catch (e) {
    await client.query('rollback').catch(() => {});
    throw new RpcError(e);
  } finally {
    client.release();
  }
}

/** Calls as a signed-in user. */
export const as = (userId) => ({
  rpc: (fn, args) => call('authenticated', { sub: userId, role: 'authenticated' }, fn, args),
  id: userId,
});
export const anon = { rpc: (fn, args) => call('anon', { role: 'anon' }, fn, args) };
export const service = { rpc: (fn, args) => call('service_role', { role: 'service_role' }, fn, args) };

/** Runs a query as a role, e.g. to prove direct table access is blocked. */
export async function queryAs(userId, text) {
  const client = await pool.connect();
  try {
    await client.query('begin');
    await client.query(`select set_config('role', 'authenticated', true), set_config('request.jwt.claims', $1, true)`,
      [JSON.stringify({ sub: userId, role: 'authenticated' })]);
    return await client.query(text);
  } catch (e) {
    throw new RpcError(e);
  } finally {
    await client.query('rollback').catch(() => {});
    client.release();
  }
}

/** Supabase Auth creating a user (sign-up or invite). The profile trigger runs as in production. */
export async function createAuthUser(email, meta) {
  const { rows } = await pool.query(`insert into auth.users (email, raw_user_meta_data) values ($1, $2) returning id`, [email, meta]);
  return rows[0].id;
}

let seq = 0;
export async function signUpOwner(name = 'Asha Rao', business = 'Asha PG') {
  seq++;
  const id = await createAuthUser(`owner${seq}@example.com`, { full_name: name, phone: `98765${String(43210 + seq).padStart(5, '0')}`, business_name: business });
  return as(id);
}

/** What the invite-tenant Edge Function does: check, create the login, then create the tenant record. */
export async function inviteTenant(owner, { name = 'Ravi Kumar', bedId, joiningDate, phone, email, rentPaise } = {}) {
  seq++;
  email ??= `tenant${seq}@example.com`;
  phone ??= `9${String(100000000 + seq).slice(-9)}`;
  const check = await owner.rpc('check_new_tenant', { p_bed_id: bedId, p_email: email, p_phone: phone });
  const userId = await createAuthUser(email, { full_name: name, phone, role: 'tenant' });
  const tenantId = await service.rpc('svc_create_tenant', {
    p_owner_id: check.ownerId, p_user_id: userId, p_bed_id: bedId, p_joining_date: joiningDate,
    p_monthly_rent_paise: rentPaise ?? null,
  });
  return { tenantId, userId, email, phone, user: as(userId) };
}

/** Tenant opens the invite link, sets a password and accepts the privacy notice. */
export async function activate(tenant) {
  await tenant.user.rpc('activate_account', { p_accept_privacy_notice: true });
  return tenant;
}

export function currentPeriod() {
  const ist = new Date(Date.now() + 330 * 60_000);
  return ist.toISOString().slice(0, 7);
}

export function todayIst() {
  return new Date(Date.now() + 330 * 60_000).toISOString().slice(0, 10);
}

export function addDays(isoDate, n) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** Owner with a property (UPI set) and one room of `beds` beds. */
export async function ownerWithRoom(beds = 3, rentPaise = 800000) {
  const owner = await signUpOwner();
  const property = await owner.rpc('create_property', { p_name: 'Sunrise PG', p_address: 'MG Road', p_city: 'Bengaluru' });
  await owner.rpc('set_property_upi', { p_id: property.id, p_upi_vpa: 'asha.pg@okicici', p_upi_payee_name: 'Asha PG' });
  const room = await owner.rpc('create_room', { p_property_id: property.id, p_room_number: '101', p_bed_count: beds, p_rent_paise: rentPaise });
  return { owner, property, room, beds: room.beds };
}

export async function rejects(promise, status, code) {
  try {
    await promise;
  } catch (e) {
    if (!(e instanceof RpcError)) throw e;
    if (status !== undefined && e.status !== status) throw new Error(`Expected status ${status}, got ${e.status} (${e.code}: ${e.message})`);
    if (code !== undefined && e.code !== code) throw new Error(`Expected ${code}, got ${e.code}: ${e.message}`);
    return e;
  }
  throw new Error(`Expected an error${code ? ` ${code}` : ''}, but the call succeeded`);
}
