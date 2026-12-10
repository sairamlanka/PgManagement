-- PG Manager on Supabase: tables.
--
-- Security model: the app never reads or writes these tables directly. Row Level Security is on for every
-- table with no policies, and table privileges are revoked from anon and authenticated, so the only way in is
-- through the functions in the next migration. Each function checks who is calling (auth.uid()), what role
-- they have, and that the rows belong to them.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create type public.user_role as enum ('OWNER', 'TENANT');
create type public.account_status as enum ('INVITED', 'ACTIVE', 'DISABLED');
create type public.bed_status as enum ('AVAILABLE', 'OCCUPIED', 'RESERVED', 'MAINTENANCE');
create type public.tenancy_status as enum ('ACTIVE', 'ENDED');
create type public.invoice_status as enum ('UNPAID', 'PARTIAL', 'PAID', 'VOID');
create type public.order_status as enum ('CREATED', 'AWAITING_CONFIRMATION', 'CONFIRMED', 'REJECTED', 'EXPIRED');
create type public.payment_method as enum ('UPI', 'CASH', 'BANK_TRANSFER');
create type public.id_type as enum ('AADHAAR', 'PAN', 'DRIVING_LICENCE', 'PASSPORT', 'VOTER_ID', 'OTHER');

-- One row per Supabase Auth user, created by a trigger on sign-up or invite.
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  role        public.user_role not null,
  full_name   text not null check (length(full_name) between 1 and 100),
  email       text not null unique,
  phone       text not null unique check (phone ~ '^\+91[6-9][0-9]{9}$'),
  status      public.account_status not null,
  created_at  timestamptz not null default now()
);

create table public.owner_profiles (
  user_id        uuid primary key references public.profiles (id) on delete cascade,
  business_name  text check (length(business_name) <= 100)
);

create table public.properties (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null references public.owner_profiles (user_id),
  name            text not null check (length(name) between 1 and 100),
  address         text not null check (length(address) between 1 and 300),
  city            text not null check (length(city) between 1 and 60),
  rent_due_day    int not null default 5 check (rent_due_day between 1 and 28),
  -- Owner's own UPI ID: rent goes straight to it, no gateway in between.
  upi_vpa         text check (upi_vpa ~ '^[A-Za-z0-9.\-_]{2,200}@[A-Za-z]{2,64}$'),
  upi_payee_name  text check (length(upi_payee_name) <= 50),
  archived_at     timestamptz,
  created_at      timestamptz not null default now()
);
create index on public.properties (owner_id);

create table public.rooms (
  id            uuid primary key default gen_random_uuid(),
  property_id   uuid not null references public.properties (id) on delete cascade,
  room_number   text not null check (length(room_number) between 1 and 20),
  floor         int check (floor between -5 and 200),
  default_rent  bigint not null check (default_rent between 0 and 100000000),
  created_at    timestamptz not null default now(),
  unique (property_id, room_number)
);

create table public.beds (
  id             uuid primary key default gen_random_uuid(),
  room_id        uuid not null references public.rooms (id) on delete cascade,
  label          text not null check (length(label) between 1 and 10),
  rent_override  bigint check (rent_override between 0 and 100000000),
  status         public.bed_status not null default 'AVAILABLE',
  updated_at     timestamptz not null default now(),
  unique (room_id, label)
);

create table public.tenants (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null unique references public.profiles (id) on delete cascade,
  owner_id         uuid not null references public.owner_profiles (user_id),
  -- Short public ID used for "pay for others", e.g. T7K2Q9XM.
  tenant_code      text not null unique,
  id_type          public.id_type,
  -- Last 4 digits only. The full Aadhaar number is never stored as text.
  id_last4         text check (id_last4 ~ '^[0-9]{4}$'),
  -- Paths in the private "id-documents" storage bucket.
  id_front_path    text,
  id_back_path     text,
  -- Set at check-out or deactivation; images are deleted after this by the retention job.
  id_delete_after  timestamptz,
  consent_at       timestamptz,
  created_at       timestamptz not null default now()
);
create index on public.tenants (owner_id);

create table public.tenancies (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id),
  bed_id         uuid not null references public.beds (id),
  monthly_rent   bigint not null check (monthly_rent between 0 and 100000000),
  joining_date   date not null,
  checkout_date  date,
  status         public.tenancy_status not null default 'ACTIVE',
  created_at     timestamptz not null default now(),
  check (checkout_date is null or checkout_date >= joining_date)
);
-- Two tenants can never hold the same bed, and a tenant can only be in one bed at a time.
create unique index tenancies_one_active_per_bed on public.tenancies (bed_id) where status = 'ACTIVE';
create unique index tenancies_one_active_per_tenant on public.tenancies (tenant_id) where status = 'ACTIVE';
create index on public.tenancies (tenant_id);

create table public.invoices (
  id           uuid primary key default gen_random_uuid(),
  invoice_no   text not null unique,
  tenancy_id   uuid not null references public.tenancies (id),
  tenant_id    uuid not null references public.tenants (id),
  owner_id     uuid not null references public.owner_profiles (user_id),
  property_id  uuid not null references public.properties (id),
  period       text not null check (period ~ '^20[0-9]{2}-(0[1-9]|1[0-2])$'),
  amount_due   bigint not null check (amount_due >= 0),
  amount_paid  bigint not null default 0 check (amount_paid >= 0),
  due_date     date not null,
  status       public.invoice_status not null default 'UNPAID',
  created_at   timestamptz not null default now(),
  unique (tenancy_id, period)
);
create index on public.invoices (owner_id, period);
create index on public.invoices (tenant_id);

create table public.payment_orders (
  id                uuid primary key default gen_random_uuid(),
  reference         text not null unique,
  payer_user_id     uuid not null references public.profiles (id),
  owner_id          uuid not null references public.owner_profiles (user_id),
  property_id       uuid not null references public.properties (id),
  amount_total      bigint not null check (amount_total > 0),
  payee_vpa         text not null,
  status            public.order_status not null default 'CREATED',
  -- 12-digit UPI reference the tenant reads from their UPI app. Unique per owner so one transfer can't be
  -- claimed twice.
  utr               text check (utr ~ '^[0-9]{12}$'),
  utr_submitted_at  timestamptz,
  reject_reason     text,
  idempotency_key   text not null,
  expires_at        timestamptz not null,
  created_at        timestamptz not null default now(),
  unique (payer_user_id, idempotency_key),
  unique (owner_id, utr)
);
create index on public.payment_orders (owner_id, status);

create table public.payment_order_items (
  id                     uuid primary key default gen_random_uuid(),
  order_id               uuid not null references public.payment_orders (id) on delete cascade,
  invoice_id             uuid not null references public.invoices (id),
  beneficiary_tenant_id  uuid not null references public.tenants (id),
  amount                 bigint not null check (amount > 0)
);
create index on public.payment_order_items (invoice_id);
create index on public.payment_order_items (order_id);

create table public.payments (
  id                    uuid primary key default gen_random_uuid(),
  order_id              uuid unique references public.payment_orders (id),
  owner_id              uuid not null references public.owner_profiles (user_id),
  amount_received       bigint not null check (amount_received > 0),
  method                public.payment_method not null,
  utr                   text,
  note                  text,
  confirmed_by_user_id  uuid not null references public.profiles (id),
  confirmed_at          timestamptz not null default now()
);
create index on public.payments (owner_id, confirmed_at);

create table public.receipts (
  id                     uuid primary key default gen_random_uuid(),
  receipt_no             text not null unique,
  invoice_id             uuid not null references public.invoices (id),
  payment_id             uuid not null references public.payments (id),
  beneficiary_tenant_id  uuid not null references public.tenants (id),
  payer_user_id          uuid references public.profiles (id),
  amount                 bigint not null check (amount > 0),
  created_at             timestamptz not null default now(),
  unique (payment_id, invoice_id)
);
create index on public.receipts (beneficiary_tenant_id);
create index on public.receipts (payer_user_id);

create table public.notifications (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles (id) on delete cascade,
  type        text not null,
  title       text not null,
  body        text not null,
  data        jsonb not null default '{}',
  -- Also email this one (money events). Delivery is done by the deliver-notification Edge Function.
  send_email  boolean not null default false,
  -- Stops scheduled reminders from repeating, e.g. "due:<invoice id>:D-3".
  dedupe_key  text,
  read_at     timestamptz,
  created_at  timestamptz not null default now(),
  unique (user_id, dedupe_key)
);
create index on public.notifications (user_id, created_at desc);

create table public.device_tokens (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  fcm_token     text not null unique,
  platform      text not null check (platform in ('android', 'ios')),
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz not null default now()
);

create table public.audit_logs (
  id             bigint generated always as identity primary key,
  actor_user_id  uuid,
  action         text not null,
  entity_type    text,
  entity_id      text,
  metadata       jsonb,
  created_at     timestamptz not null default now()
);
create index on public.audit_logs (actor_user_id, created_at);
create index on public.audit_logs (entity_type, entity_id);

-- Settings for calling Edge Functions from the database (function base URL and a shared secret).
-- Filled in once after deploy; readable only by the database owner.
create table private.settings (
  key    text primary key,
  value  text not null
);

-- Lock everything down: no direct table access for app users, RLS on as a second wall.
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
