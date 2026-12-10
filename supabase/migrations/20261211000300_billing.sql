-- Monthly rent, dashboards and the tenant home screen.

create function private.invoice_json(i public.invoices) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', i.id, 'invoiceNo', i.invoice_no, 'period', i.period,
    'amountDuePaise', i.amount_due, 'amountPaidPaise', i.amount_paid,
    'outstandingPaise', case when i.status = 'VOID' then 0 else i.amount_due - i.amount_paid end,
    'dueDate', i.due_date, 'status', i.status, 'tenantId', i.tenant_id, 'tenantName', u.full_name,
    'propertyName', p.name, 'roomNumber', r.room_number, 'bedLabel', b.label
  )
  from public.tenancies ty join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
  join public.properties p on p.id = r.property_id join public.tenants t on t.id = i.tenant_id
  join public.profiles u on u.id = t.user_id
  where ty.id = i.tenancy_id
$$;

-- Creates the month's invoice for every stay that overlaps it. Safe to run any number of times: the
-- (tenancy, period) unique key skips invoices that already exist. Tells each tenant about their new bill.
create function private.generate_invoices(p_period text, p_owner_id uuid default null) returns int
language plpgsql security definer set search_path = '' as $$
declare
  s date := private.period_start(p_period);
  e date := private.period_end(p_period);
  rec record;
  v_amount bigint;
  v_due date;
  v_id uuid;
  created int := 0;
begin
  if p_period !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' then perform private.fail('INVALID_PERIOD', 'Period must be YYYY-MM'); end if;
  for rec in
    select ty.*, t.owner_id, t.user_id, r.property_id, p.rent_due_day, p.name as property_name
    from public.tenancies ty join public.tenants t on t.id = ty.tenant_id join public.beds b on b.id = ty.bed_id
    join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id
    where ty.joining_date <= e and (ty.checkout_date is null or ty.checkout_date >= s)
      and (p_owner_id is null or t.owner_id = p_owner_id)
      and not exists (select 1 from public.invoices i where i.tenancy_id = ty.id and i.period = p_period)
  loop
    v_amount := private.rent_for_period(rec.monthly_rent, p_period, rec.joining_date, rec.checkout_date);
    continue when v_amount <= 0;
    v_due := make_date(extract(year from s)::int, extract(month from s)::int, rec.rent_due_day);
    if to_char(rec.joining_date, 'YYYY-MM') = p_period and rec.joining_date > v_due then v_due := rec.joining_date; end if;
    insert into public.invoices (invoice_no, tenancy_id, tenant_id, owner_id, property_id, period, amount_due, due_date)
    values ('INV-' || replace(p_period, '-', '') || '-' || private.random_code(6), rec.id, rec.tenant_id, rec.owner_id,
            rec.property_id, p_period, v_amount, v_due)
    on conflict (tenancy_id, period) do nothing
    returning id into v_id;
    if v_id is not null then
      created := created + 1;
      perform private.notify(rec.user_id, 'invoice.generated', 'Rent for ' || private.period_label(p_period),
        format('%s is due on %s at %s.', private.inr(v_amount), private.short_date(v_due), rec.property_name),
        jsonb_build_object('period', p_period), true);
    end if;
  end loop;
  if created > 0 then
    insert into public.audit_logs (actor_user_id, action, metadata)
    values (p_owner_id, 'invoice.generate', jsonb_build_object('period', p_period, 'created', created));
  end if;
  return created;
end $$;

-- Owner raises a month's rent now instead of waiting for the nightly job.
create function public.generate_invoices(p_period text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  return jsonb_build_object('created', private.generate_invoices(p_period, private.owner_id()));
end $$;

create function public.owner_invoices(p_period text default null, p_status public.invoice_status default null,
                                      p_property_id uuid default null, p_tenant_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  return coalesce((
    select jsonb_agg(private.invoice_json(i) order by i.period desc, i.due_date)
    from (select * from public.invoices i
          where i.owner_id = v_owner and (p_period is null or i.period = p_period) and (p_status is null or i.status = p_status)
            and (p_property_id is null or i.property_id = p_property_id) and (p_tenant_id is null or i.tenant_id = p_tenant_id)
          order by i.period desc, i.due_date limit 500) i
  ), '[]'::jsonb);
end $$;

-- Cancels an invoice raised in error. Only untouched unpaid invoices.
create function public.void_invoice(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  update public.invoices set status = 'VOID' where id = p_id and owner_id = v_owner and status = 'UNPAID' and amount_paid = 0;
  if not found then perform private.fail('CANNOT_VOID', 'Only unpaid invoices can be cancelled'); end if;
  perform private.audit('invoice.void', 'invoice', p_id::text);
end $$;

-- Owner dashboard, optionally for one property.
create function public.owner_dashboard(p_property_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_owner uuid := private.owner_id();
  v_period text := private.current_period();
  v_start timestamptz := (private.period_start(v_period)::timestamp at time zone 'Asia/Kolkata');
  v_end timestamptz := ((private.period_end(v_period) + 1)::timestamp at time zone 'Asia/Kolkata');
  v_today date := private.today_ist();
begin
  return jsonb_build_object(
    'period', v_period,
    'properties', (select count(*) from public.properties p where p.owner_id = v_owner and p.archived_at is null
                   and (p_property_id is null or p.id = p_property_id)),
    'rooms', (select count(*) from public.rooms r join public.properties p on p.id = r.property_id
              where p.owner_id = v_owner and p.archived_at is null and (p_property_id is null or p.id = p_property_id)),
    'beds', private.bed_counts(v_owner, p_property_id),
    'tenants', (select count(*) from public.tenancies ty join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
                join public.properties p on p.id = r.property_id
                where ty.status = 'ACTIVE' and p.owner_id = v_owner and p.archived_at is null
                  and (p_property_id is null or p.id = p_property_id)),
    -- Money confirmed as received this month (UPI confirmed by the owner, or cash recorded).
    'collectedThisMonthPaise', (select coalesce(sum(rc.amount), 0) from public.receipts rc
                                join public.payments pm on pm.id = rc.payment_id join public.invoices i on i.id = rc.invoice_id
                                where i.owner_id = v_owner and (p_property_id is null or i.property_id = p_property_id)
                                  and pm.confirmed_at >= v_start and pm.confirmed_at < v_end),
    'pendingPaise', (select coalesce(sum(i.amount_due - i.amount_paid), 0) from public.invoices i
                     where i.owner_id = v_owner and (p_property_id is null or i.property_id = p_property_id)
                       and i.status in ('UNPAID', 'PARTIAL') and i.period <= v_period),
    'pendingTenants', coalesce((
      select jsonb_agg(x.j order by x.oldest)
      from (
        select min(i.due_date) as oldest, jsonb_build_object(
          'tenantId', i.tenant_id,
          'tenantName', min(u.full_name),
          'place', min(p.name || ' · Room ' || r.room_number || ' · Bed ' || b.label),
          'outstandingPaise', sum(i.amount_due - i.amount_paid),
          'oldestDue', min(i.due_date),
          'overdue', min(i.due_date) < v_today,
          'invoices', count(*)) as j
        from public.invoices i join public.tenancies ty on ty.id = i.tenancy_id join public.beds b on b.id = ty.bed_id
        join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id
        join public.tenants t on t.id = i.tenant_id join public.profiles u on u.id = t.user_id
        where i.owner_id = v_owner and (p_property_id is null or i.property_id = p_property_id)
          and i.status in ('UNPAID', 'PARTIAL') and i.period <= v_period
        group by i.tenant_id
      ) x
    ), '[]'::jsonb)
  );
end $$;

-- ---------- tenant side ----------

create function public.tenant_invoices() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tenants := private.my_tenant();
begin
  return coalesce((
    select jsonb_agg(private.invoice_json(i) order by i.period desc)
    from (select * from public.invoices where tenant_id = t.id and status <> 'VOID' order by period desc limit 60) i
  ), '[]'::jsonb);
end $$;

-- Tenant home: only the caller's own data.
create function public.tenant_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  t public.tenants := private.my_tenant();
  v_period text := private.current_period();
  v_open jsonb;
begin
  select coalesce(jsonb_agg(private.invoice_json(i) order by i.due_date), '[]'::jsonb) into v_open
  from public.invoices i where i.tenant_id = t.id and i.status in ('UNPAID', 'PARTIAL');

  return jsonb_build_object(
    'fullName', (select full_name from public.profiles where id = t.user_id),
    'tenantCode', t.tenant_code,
    'idMasked', case when t.id_last4 is null then null else 'XXXX XXXX ' || t.id_last4 end,
    'stay', (select jsonb_build_object(
               'propertyName', p.name, 'propertyAddress', p.address, 'roomNumber', r.room_number, 'bedLabel', b.label,
               'monthlyRentPaise', ty.monthly_rent, 'joiningDate', ty.joining_date, 'rentDueDay', p.rent_due_day)
             from public.tenancies ty join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
             join public.properties p on p.id = r.property_id
             where ty.tenant_id = t.id and ty.status = 'ACTIVE'),
    'currentMonth', (select private.invoice_json(i) from public.invoices i
                     where i.tenant_id = t.id and i.period = v_period and i.status <> 'VOID' limit 1),
    'outstandingPaise', coalesce((select sum((x ->> 'outstandingPaise')::bigint) from jsonb_array_elements(v_open) x), 0),
    'nextDueDate', (select min(x ->> 'dueDate') from jsonb_array_elements(v_open) x),
    'openInvoices', v_open,
    'recentPayments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'receiptId', rc.id, 'receiptNo', rc.receipt_no, 'period', i.period, 'amountPaise', rc.amount,
        'paidAt', pm.confirmed_at, 'paidBySelf', rc.payer_user_id = t.user_id) order by rc.created_at desc)
      from (select * from public.receipts where beneficiary_tenant_id = t.id order by created_at desc limit 5) rc
      join public.invoices i on i.id = rc.invoice_id join public.payments pm on pm.id = rc.payment_id
    ), '[]'::jsonb)
  );
end $$;
