-- Properties, rooms, beds and tenants: the owner's side. Every function starts with private.owner_id(),
-- and every query is scoped to that owner, so an id belonging to someone else looks exactly like an id
-- that doesn't exist (404).

-- ---------- shapes ----------

create function private.bed_json(b public.beds, p_room_rent bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', b.id,
    'label', b.label,
    'status', b.status,
    'rentPaise', coalesce(b.rent_override, p_room_rent),
    'rentOverridePaise', b.rent_override,
    'occupant', (
      select jsonb_build_object('tenantId', t.id, 'tenancyId', ty.id, 'fullName', p.full_name)
      from public.tenancies ty join public.tenants t on t.id = ty.tenant_id join public.profiles p on p.id = t.user_id
      where ty.bed_id = b.id and ty.status = 'ACTIVE'
    )
  )
$$;

create function private.room_json(r public.rooms) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id, 'roomNumber', r.room_number, 'floor', r.floor, 'defaultRent', r.default_rent,
    'beds', coalesce((select jsonb_agg(private.bed_json(b, r.default_rent) order by length(b.label), b.label)
                      from public.beds b where b.room_id = r.id), '[]'::jsonb)
  )
$$;

create function private.bed_counts(p_owner uuid, p_property uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'total', count(b.id),
    'AVAILABLE', count(b.id) filter (where b.status = 'AVAILABLE'),
    'OCCUPIED', count(b.id) filter (where b.status = 'OCCUPIED'),
    'RESERVED', count(b.id) filter (where b.status = 'RESERVED'),
    'MAINTENANCE', count(b.id) filter (where b.status = 'MAINTENANCE')
  )
  from public.beds b join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id
  where p.owner_id = p_owner and p.archived_at is null and (p_property is null or p.id = p_property)
$$;

create function private.property_json(p public.properties) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'name', p.name, 'address', p.address, 'city', p.city, 'rentDueDay', p.rent_due_day,
    'upiVpa', p.upi_vpa, 'upiPayeeName', p.upi_payee_name, 'createdAt', p.created_at
  )
$$;

-- ---------- ownership checks with row locks ----------

create function private.owned_property(p_owner uuid, p_id uuid) returns public.properties
language plpgsql stable security definer set search_path = '' as $$
declare v public.properties;
begin
  select * into v from public.properties where id = p_id and owner_id = p_owner and archived_at is null;
  if v.id is null then perform private.not_found(); end if;
  return v;
end $$;

create function private.owned_room(p_owner uuid, p_id uuid) returns public.rooms
language plpgsql stable security definer set search_path = '' as $$
declare v public.rooms;
begin
  select r.* into v from public.rooms r join public.properties p on p.id = r.property_id
  where r.id = p_id and p.owner_id = p_owner and p.archived_at is null;
  if v.id is null then perform private.not_found(); end if;
  return v;
end $$;

-- SELECT ... FOR UPDATE on a bed the owner owns, so allocation, moves and status changes can't race.
create function private.lock_owned_bed(p_owner uuid, p_id uuid) returns public.beds
language plpgsql security definer set search_path = '' as $$
declare v public.beds;
begin
  select b.* into v from public.beds b
  join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id
  where b.id = p_id and p.owner_id = p_owner and p.archived_at is null
  for update of b;
  if v.id is null then perform private.not_found(); end if;
  return v;
end $$;

create function private.owned_tenant(p_owner uuid, p_id uuid) returns public.tenants
language plpgsql stable security definer set search_path = '' as $$
declare v public.tenants;
begin
  select * into v from public.tenants where id = p_id and owner_id = p_owner;
  if v.id is null then perform private.not_found(); end if;
  return v;
end $$;

-- ---------- me ----------

create function public.me() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  select jsonb_build_object(
    'id', p.id, 'fullName', p.full_name, 'email', p.email, 'phone', p.phone, 'role', p.role, 'status', p.status,
    'businessName', o.business_name, 'tenantCode', t.tenant_code
  ) into v
  from public.profiles p
  left join public.owner_profiles o on o.user_id = p.id
  left join public.tenants t on t.user_id = p.id
  where p.id = auth.uid() and p.status <> 'DISABLED';
  if v is null then perform private.fail('UNAUTHENTICATED', 'Please sign in', 401); end if;
  return v;
end $$;

-- ---------- properties ----------

create function public.list_properties() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  return coalesce((
    select jsonb_agg(private.property_json(p)
             || jsonb_build_object('roomCount', (select count(*) from public.rooms r where r.property_id = p.id),
                                   'beds', private.bed_counts(v_owner, p.id))
             order by p.created_at)
    from public.properties p where p.owner_id = v_owner and p.archived_at is null
  ), '[]'::jsonb);
end $$;

create function public.get_property(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v public.properties := private.owned_property(private.owner_id(), p_id);
begin
  return private.property_json(v) || jsonb_build_object('rooms', coalesce((
    select jsonb_agg(private.room_json(r) order by r.floor nulls first, length(r.room_number), r.room_number)
    from public.rooms r where r.property_id = v.id), '[]'::jsonb));
end $$;

create function public.create_property(p_name text, p_address text, p_city text, p_rent_due_day int default 5)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); v public.properties;
begin
  insert into public.properties (owner_id, name, address, city, rent_due_day)
  values (v_owner, trim(p_name), trim(p_address), trim(p_city), coalesce(p_rent_due_day, 5))
  returning * into v;
  perform private.audit('property.create', 'property', v.id::text);
  return public.get_property(v.id);
end $$;

create function public.update_property(p_id uuid, p_name text default null, p_address text default null,
                                       p_city text default null, p_rent_due_day int default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.properties := private.owned_property(private.owner_id(), p_id);
begin
  update public.properties set
    name = coalesce(trim(p_name), name), address = coalesce(trim(p_address), address),
    city = coalesce(trim(p_city), city), rent_due_day = coalesce(p_rent_due_day, rent_due_day)
  where id = v.id;
  perform private.audit('property.update', 'property', v.id::text);
  return public.get_property(v.id);
end $$;

create function public.set_property_upi(p_id uuid, p_upi_vpa text, p_upi_payee_name text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.properties := private.owned_property(private.owner_id(), p_id);
begin
  if trim(p_upi_vpa) !~ '^[A-Za-z0-9.\-_]{2,200}@[A-Za-z]{2,64}$' then
    perform private.fail('INVALID_UPI', 'Enter a valid UPI ID, like name@okicici');
  end if;
  update public.properties set upi_vpa = trim(p_upi_vpa), upi_payee_name = nullif(trim(p_upi_payee_name), '')
  where id = v.id;
  perform private.audit('property.upi_set', 'property', v.id::text, jsonb_build_object('upiVpa', trim(p_upi_vpa)));
  return public.get_property(v.id);
end $$;

-- Refused while any tenant is still in one of its beds.
create function public.archive_property(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v public.properties := private.owned_property(private.owner_id(), p_id);
begin
  if exists (select 1 from public.tenancies ty join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
             where r.property_id = v.id and ty.status = 'ACTIVE') then
    perform private.fail('PROPERTY_OCCUPIED', 'Check out all tenants before removing this property', 409);
  end if;
  update public.properties set archived_at = now() where id = v.id;
  perform private.audit('property.archive', 'property', v.id::text);
end $$;

-- ---------- rooms and beds ----------

create function public.create_room(p_property_id uuid, p_room_number text, p_bed_count int, p_rent_paise bigint,
                                   p_floor int default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_prop public.properties := private.owned_property(private.owner_id(), p_property_id); v public.rooms;
begin
  if p_bed_count is null or p_bed_count not between 1 and 20 then
    perform private.fail('INVALID_BED_COUNT', 'A room can have 1 to 20 beds');
  end if;
  if exists (select 1 from public.rooms where property_id = v_prop.id and room_number = trim(p_room_number)) then
    perform private.fail('ROOM_EXISTS', 'This property already has a room with that number', 409);
  end if;
  insert into public.rooms (property_id, room_number, floor, default_rent)
  values (v_prop.id, trim(p_room_number), p_floor, p_rent_paise) returning * into v;
  insert into public.beds (room_id, label) select v.id, private.bed_label(i) from generate_series(0, p_bed_count - 1) i;
  perform private.audit('room.create', 'room', v.id::text, jsonb_build_object('propertyId', v_prop.id, 'beds', p_bed_count));
  return private.room_json(v);
end $$;

create function public.update_room(p_room_id uuid, p_room_number text default null, p_floor int default null,
                                   p_rent_paise bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.rooms := private.owned_room(private.owner_id(), p_room_id);
begin
  update public.rooms set room_number = coalesce(trim(p_room_number), room_number), floor = coalesce(p_floor, floor),
    default_rent = coalesce(p_rent_paise, default_rent)
  where id = v.id returning * into v;
  perform private.audit('room.update', 'room', v.id::text);
  return private.room_json(v);
end $$;

-- Only if none of its beds has ever been allocated, so history stays intact.
create function public.delete_room(p_room_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v public.rooms := private.owned_room(private.owner_id(), p_room_id);
begin
  if exists (select 1 from public.tenancies ty join public.beds b on b.id = ty.bed_id where b.room_id = v.id) then
    perform private.fail('ROOM_IN_USE', 'This room has tenant history and cannot be deleted', 409);
  end if;
  delete from public.rooms where id = v.id;
  perform private.audit('room.delete', 'room', v.id::text);
end $$;

create function public.add_bed(p_room_id uuid, p_label text default null, p_rent_override_paise bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_room public.rooms := private.owned_room(private.owner_id(), p_room_id); v_label text := nullif(trim(p_label), '');
  v public.beds; i int := 0;
begin
  if v_label is null then
    while exists (select 1 from public.beds where room_id = v_room.id and label = private.bed_label(i)) loop i := i + 1; end loop;
    v_label := private.bed_label(i);
  elsif exists (select 1 from public.beds where room_id = v_room.id and label = v_label) then
    perform private.fail('BED_EXISTS', 'This room already has a bed with that label', 409);
  end if;
  insert into public.beds (room_id, label, rent_override) values (v_room.id, v_label, p_rent_override_paise) returning * into v;
  perform private.audit('bed.create', 'bed', v.id::text, jsonb_build_object('roomId', v_room.id));
  return private.bed_json(v, v_room.default_rent);
end $$;

-- Manual status (Available / Reserved / Maintenance), label and rent. A bed with a tenant in it can't be
-- changed here: check the tenant out or move them first.
create function public.update_bed(p_bed_id uuid, p_status public.bed_status default null, p_label text default null,
                                  p_rent_override_paise bigint default null, p_clear_rent_override boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); v public.beds := private.lock_owned_bed(v_owner, p_bed_id); v_rent bigint;
begin
  if p_status is not null and p_status <> v.status then
    if p_status = 'OCCUPIED' then
      perform private.fail('INVALID_STATUS', 'A bed becomes occupied when you add a tenant to it');
    end if;
    if v.status = 'OCCUPIED' or exists (select 1 from public.tenancies where bed_id = v.id and status = 'ACTIVE') then
      perform private.fail('BED_OCCUPIED', 'Check the tenant out or move them before changing this bed', 409);
    end if;
  end if;
  update public.beds set
    status = coalesce(p_status, status),
    label = coalesce(nullif(trim(p_label), ''), label),
    rent_override = case when p_clear_rent_override then null else coalesce(p_rent_override_paise, rent_override) end,
    updated_at = now()
  where id = v.id returning * into v;
  select default_rent into v_rent from public.rooms where id = v.room_id;
  perform private.audit('bed.update', 'bed', v.id::text, jsonb_build_object('status', v.status));
  return private.bed_json(v, v_rent);
end $$;

create function public.delete_bed(p_bed_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v public.beds := private.lock_owned_bed(private.owner_id(), p_bed_id);
begin
  if exists (select 1 from public.tenancies where bed_id = v.id) then
    perform private.fail('BED_IN_USE', 'This bed has tenant history and cannot be deleted', 409);
  end if;
  delete from public.beds where id = v.id;
  perform private.audit('bed.delete', 'bed', v.id::text);
end $$;

-- Availability board: every bed across the owner's properties.
create function public.bed_board(p_property_id uuid default null, p_status public.bed_status default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  return jsonb_build_object(
    'summary', private.bed_counts(v_owner, p_property_id),
    'beds', coalesce((
      select jsonb_agg(private.bed_json(b, r.default_rent) || jsonb_build_object(
               'roomId', r.id, 'roomNumber', r.room_number, 'floor', r.floor, 'propertyId', p.id, 'propertyName', p.name)
             order by p.name, length(r.room_number), r.room_number, length(b.label), b.label)
      from public.beds b join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id
      where p.owner_id = v_owner and p.archived_at is null
        and (p_property_id is null or p.id = p_property_id) and (p_status is null or b.status = p_status)
    ), '[]'::jsonb)
  );
end $$;

-- ---------- tenants ----------

create function private.tenant_summary(t public.tenants) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', t.id, 'tenantCode', t.tenant_code, 'fullName', u.full_name, 'phone', u.phone,
    'accountStatus', case when u.status = 'DISABLED' then 'DEACTIVATED' when u.status = 'INVITED' then 'INVITED'
                          when c.id is not null then 'ACTIVE' else 'CHECKED_OUT' end,
    'current', case when c.id is null then null else jsonb_build_object(
      'tenancyId', c.id, 'propertyId', p.id, 'propertyName', p.name, 'roomNumber', r.room_number,
      'bedId', b.id, 'bedLabel', b.label, 'monthlyRentPaise', c.monthly_rent, 'joiningDate', c.joining_date) end
  )
  from public.profiles u
  left join public.tenancies c on c.tenant_id = t.id and c.status = 'ACTIVE'
  left join public.beds b on b.id = c.bed_id
  left join public.rooms r on r.id = b.room_id
  left join public.properties p on p.id = r.property_id
  where u.id = t.user_id
$$;

create function public.list_tenants(p_q text default null, p_property_id uuid default null, p_status text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); v_q text := nullif(trim(p_q), '');
  v_digits text := regexp_replace(coalesce(p_q, ''), '[^0-9]', '', 'g');
begin
  return coalesce((
    select jsonb_agg(private.tenant_summary(t) order by u.full_name)
    from public.tenants t join public.profiles u on u.id = t.user_id
    where t.id in (
      select t2.id from public.tenants t2 join public.profiles u2 on u2.id = t2.user_id
      left join public.tenancies c on c.tenant_id = t2.id and c.status = 'ACTIVE'
      left join public.beds b on b.id = c.bed_id left join public.rooms r on r.id = b.room_id
      where t2.owner_id = v_owner
        and (v_q is null or u2.full_name ilike '%' || v_q || '%' or t2.tenant_code = upper(v_q)
             or (length(v_digits) >= 3 and u2.phone like '%' || v_digits || '%') or lower(r.room_number) = lower(v_q))
        and (p_property_id is null or r.property_id = p_property_id)
        and (p_status is null
             or (p_status = 'active' and u2.status = 'ACTIVE' and c.id is not null)
             or (p_status = 'invited' and u2.status = 'INVITED')
             or (p_status = 'checked_out' and c.id is null and u2.status <> 'DISABLED')
             or (p_status = 'deactivated' and u2.status = 'DISABLED'))
      limit 500)
  ), '[]'::jsonb);
end $$;

create function public.get_tenant(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(private.owner_id(), p_id);
begin
  return private.tenant_summary(t) || jsonb_build_object(
    'email', (select email from public.profiles where id = t.user_id),
    'idType', t.id_type,
    'idMasked', case when t.id_last4 is null then null else 'XXXX XXXX ' || t.id_last4 end,
    'idDocuments', jsonb_build_object('front', t.id_front_path is not null, 'back', t.id_back_path is not null),
    'consentAt', t.consent_at,
    'history', coalesce((
      select jsonb_agg(jsonb_build_object(
        'tenancyId', ty.id, 'status', ty.status, 'propertyName', p.name, 'roomNumber', r.room_number,
        'bedLabel', b.label, 'monthlyRentPaise', ty.monthly_rent, 'joiningDate', ty.joining_date,
        'checkoutDate', ty.checkout_date) order by ty.created_at desc)
      from public.tenancies ty join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
      join public.properties p on p.id = r.property_id
      where ty.tenant_id = t.id), '[]'::jsonb)
  );
end $$;

-- Checks a new tenant before the invite-tenant Edge Function creates their login.
create function public.check_new_tenant(p_bed_id uuid, p_email text, p_phone text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); v_status public.bed_status; v_prop text;
begin
  select b.status, p.name into v_status, v_prop from public.beds b join public.rooms r on r.id = b.room_id
  join public.properties p on p.id = r.property_id
  where b.id = p_bed_id and p.owner_id = v_owner and p.archived_at is null;
  if v_status is null then perform private.not_found(); end if;
  if v_status not in ('AVAILABLE', 'RESERVED') then perform private.fail('BED_NOT_AVAILABLE', 'This bed is not available', 409); end if;
  if private.normalize_phone(p_phone) is null then perform private.fail('INVALID_PHONE', 'Enter a valid Indian mobile number'); end if;
  if exists (select 1 from public.profiles where email = lower(trim(p_email))) then
    perform private.fail('TENANT_EXISTS', 'An account with this email already exists', 409);
  end if;
  if exists (select 1 from public.profiles where phone = private.normalize_phone(p_phone)) then
    perform private.fail('TENANT_EXISTS', 'An account with this mobile number already exists', 409);
  end if;
  return jsonb_build_object('ownerId', v_owner, 'propertyName', v_prop);
end $$;

-- Called only by the invite-tenant Edge Function (service role) right after it creates the tenant's login.
-- One transaction: lock the bed, check it's free, create tenant and stay, mark the bed occupied, raise rent
-- from the joining month to this month.
create function public.svc_create_tenant(p_owner_id uuid, p_user_id uuid, p_bed_id uuid, p_joining_date date,
                                         p_monthly_rent_paise bigint default null, p_id_type public.id_type default null,
                                         p_id_last4 text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_bed public.beds := private.lock_owned_bed(p_owner_id, p_bed_id); v_rent bigint; v_tenant uuid; v_tenancy uuid;
  v_code text; v_period text;
begin
  if v_bed.status not in ('AVAILABLE', 'RESERVED') then perform private.fail('BED_NOT_AVAILABLE', 'This bed is not available', 409); end if;
  if not exists (select 1 from public.profiles where id = p_user_id and role = 'TENANT' and status = 'INVITED')
     or exists (select 1 from public.tenants where user_id = p_user_id) then
    perform private.fail('INVALID_USER', 'Tenant login is not in the expected state', 409);
  end if;
  if p_joining_date > private.today_ist() + 60 then perform private.fail('INVALID_DATE', 'Joining date is too far ahead'); end if;
  select coalesce(p_monthly_rent_paise, v_bed.rent_override, r.default_rent) into v_rent from public.rooms r where r.id = v_bed.room_id;
  loop
    v_code := 'T' || private.random_code(7);
    exit when not exists (select 1 from public.tenants where tenant_code = v_code);
  end loop;
  insert into public.tenants (user_id, owner_id, tenant_code, id_type, id_last4)
  values (p_user_id, p_owner_id, v_code, coalesce(p_id_type, case when p_id_last4 is not null then 'AADHAAR'::public.id_type end), p_id_last4)
  returning id into v_tenant;
  insert into public.tenancies (tenant_id, bed_id, monthly_rent, joining_date) values (v_tenant, v_bed.id, v_rent, p_joining_date)
  returning id into v_tenancy;
  update public.beds set status = 'OCCUPIED', updated_at = now() where id = v_bed.id;
  insert into public.audit_logs (actor_user_id, action, entity_type, entity_id, metadata)
  values (p_owner_id, 'tenant.create', 'tenant', v_tenant::text, jsonb_build_object('bedId', v_bed.id, 'tenancyId', v_tenancy));
  v_period := to_char(p_joining_date, 'YYYY-MM');
  while v_period <= private.current_period() loop
    perform private.generate_invoices(v_period, p_owner_id);
    v_period := to_char(private.period_start(v_period) + interval '1 month', 'YYYY-MM');
  end loop;
  return v_tenant;
end $$;

create function public.update_tenant(p_id uuid, p_full_name text default null, p_phone text default null,
                                     p_id_type public.id_type default null, p_id_last4 text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); t public.tenants := private.owned_tenant(v_owner, p_id); v_phone text;
begin
  if p_phone is not null then
    v_phone := private.normalize_phone(p_phone);
    if v_phone is null then perform private.fail('INVALID_PHONE', 'Enter a valid Indian mobile number'); end if;
    if exists (select 1 from public.profiles where phone = v_phone and id <> t.user_id) then
      perform private.fail('TENANT_EXISTS', 'An account with this mobile number already exists', 409);
    end if;
  end if;
  if p_id_last4 is not null and p_id_last4 !~ '^[0-9]{4}$' then perform private.fail('INVALID_ID', 'Enter only the last 4 digits'); end if;
  update public.profiles set full_name = coalesce(nullif(trim(p_full_name), ''), full_name), phone = coalesce(v_phone, phone)
  where id = t.user_id;
  update public.tenants set id_type = coalesce(p_id_type, id_type), id_last4 = coalesce(p_id_last4, id_last4) where id = t.id;
  perform private.audit('tenant.update', 'tenant', t.id::text);
  return public.get_tenant(t.id);
end $$;

-- For the resend-invite Edge Function.
create function public.tenant_invite_target(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(private.owner_id(), p_id); v jsonb;
begin
  select jsonb_build_object('userId', u.id, 'email', u.email, 'fullName', u.full_name, 'status', u.status) into v
  from public.profiles u where u.id = t.user_id;
  if v ->> 'status' <> 'INVITED' then perform private.fail('ALREADY_ACTIVE', 'This tenant has already activated their account'); end if;
  perform private.audit('tenant.invite_resent', 'tenant', t.id::text);
  return v;
end $$;

create function public.move_tenant(p_id uuid, p_bed_id uuid, p_monthly_rent_paise bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); t public.tenants := private.owned_tenant(v_owner, p_id);
  ty public.tenancies; v_target public.beds; v_from uuid; v_place jsonb;
begin
  select * into ty from public.tenancies where tenant_id = t.id and status = 'ACTIVE';
  if ty.id is null then perform private.fail('NOT_CHECKED_IN', 'This tenant has no current bed'); end if;
  if ty.bed_id = p_bed_id then perform private.fail('SAME_BED', 'The tenant is already in this bed'); end if;
  -- Lock both beds in a fixed order so two moves can't deadlock.
  if ty.bed_id < p_bed_id then
    perform private.lock_owned_bed(v_owner, ty.bed_id); v_target := private.lock_owned_bed(v_owner, p_bed_id);
  else
    v_target := private.lock_owned_bed(v_owner, p_bed_id); perform private.lock_owned_bed(v_owner, ty.bed_id);
  end if;
  if v_target.status not in ('AVAILABLE', 'RESERVED') then perform private.fail('BED_NOT_AVAILABLE', 'This bed is not available', 409); end if;
  v_from := ty.bed_id;
  update public.tenancies set bed_id = v_target.id, monthly_rent = coalesce(p_monthly_rent_paise, monthly_rent) where id = ty.id;
  update public.beds set status = 'AVAILABLE', updated_at = now() where id = v_from;
  update public.beds set status = 'OCCUPIED', updated_at = now() where id = v_target.id;
  perform private.audit('tenant.move', 'tenant', t.id::text, jsonb_build_object('fromBed', v_from, 'toBed', v_target.id));
  select jsonb_build_object('room', r.room_number, 'bed', b.label, 'property', p.name) into v_place
  from public.beds b join public.rooms r on r.id = b.room_id join public.properties p on p.id = r.property_id where b.id = v_target.id;
  perform private.notify(t.user_id, 'tenant.moved', 'Your bed has changed',
    format('You''ve been moved to room %s, bed %s at %s.', v_place ->> 'room', v_place ->> 'bed', v_place ->> 'property'),
    jsonb_build_object('tenancyId', ty.id));
  return public.get_tenant(t.id);
end $$;

create function public.checkout_tenant(p_id uuid, p_checkout_date date) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); t public.tenants := private.owned_tenant(v_owner, p_id); ty public.tenancies;
begin
  select * into ty from public.tenancies where tenant_id = t.id and status = 'ACTIVE';
  if ty.id is null then perform private.fail('NOT_CHECKED_IN', 'This tenant is already checked out'); end if;
  if p_checkout_date < ty.joining_date then perform private.fail('INVALID_DATE', 'Check-out date is before the joining date'); end if;
  perform private.lock_owned_bed(v_owner, ty.bed_id);
  update public.tenancies set status = 'ENDED', checkout_date = p_checkout_date where id = ty.id;
  update public.beds set status = 'AVAILABLE', updated_at = now() where id = ty.bed_id;
  update public.tenants set id_delete_after = p_checkout_date + interval '90 days' where id = t.id;
  perform private.audit('tenant.checkout', 'tenant', t.id::text, jsonb_build_object('bedId', ty.bed_id, 'checkoutDate', p_checkout_date));
  perform private.notify(t.user_id, 'tenant.checked_out', 'Check-out recorded',
    format('Your PG owner recorded your check-out on %s. Any unpaid rent still shows in the app.', private.short_date(p_checkout_date)),
    '{}'::jsonb, true);
  return public.get_tenant(t.id);
end $$;

-- Locks the tenant out: no sign-in, all sessions ended, no more pushes. Their records stay for the owner.
create function public.deactivate_tenant(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(private.owner_id(), p_id);
begin
  if exists (select 1 from public.tenancies where tenant_id = t.id and status = 'ACTIVE') then
    perform private.fail('STILL_CHECKED_IN', 'Check the tenant out before deactivating them', 409);
  end if;
  update public.profiles set status = 'DISABLED' where id = t.user_id;
  update auth.users set banned_until = 'infinity' where id = t.user_id;
  delete from auth.sessions where user_id = t.user_id;
  delete from public.device_tokens where user_id = t.user_id;
  update public.tenants set id_delete_after = coalesce(id_delete_after, now() + interval '90 days') where id = t.id;
  perform private.audit('tenant.deactivate', 'tenant', t.id::text);
  return public.get_tenant(t.id);
end $$;

-- Tenant finishes activation after setting their password from the invite email.
create function public.activate_account(p_accept_privacy_notice boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_user public.profiles; t public.tenants;
begin
  select * into v_user from public.profiles where id = auth.uid();
  if v_user.id is null or v_user.role <> 'TENANT' then perform private.fail('FORBIDDEN', 'Nothing to activate', 403); end if;
  if v_user.status = 'DISABLED' then perform private.fail('FORBIDDEN', 'This account is deactivated', 403); end if;
  if not coalesce(p_accept_privacy_notice, false) then
    perform private.fail('CONSENT_REQUIRED', 'Please accept the privacy notice to continue');
  end if;
  select * into t from public.tenants where user_id = v_user.id;
  if v_user.status = 'INVITED' then
    update public.profiles set status = 'ACTIVE' where id = v_user.id;
    update public.tenants set consent_at = now() where id = t.id;
    perform private.audit('tenant.activated', 'user', v_user.id::text);
    if t.id is not null then
      perform private.notify(t.owner_id, 'tenant.activated', 'Tenant joined the app',
        format('%s has set up their account and can now pay rent in the app.', v_user.full_name),
        jsonb_build_object('tenantId', t.id));
    end if;
  end if;
  return public.me();
end $$;

-- ---------- ID documents (private storage bucket "id-documents") ----------
-- The id-document Edge Function does the storage work with the service role after these checks.

-- Owner check before an upload; returns the folder the file must go in.
create function public.id_document_upload_target(p_tenant_id uuid, p_side text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); t public.tenants := private.owned_tenant(v_owner, p_tenant_id);
begin
  if p_side not in ('front', 'back') then perform private.fail('INVALID_SIDE', 'Side must be front or back'); end if;
  return jsonb_build_object('folder', v_owner || '/' || t.id);
end $$;

-- Service role only: record the uploaded file and return the old path so it can be removed.
create function public.svc_set_id_document(p_owner_id uuid, p_tenant_id uuid, p_side text, p_path text) returns text
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(p_owner_id, p_tenant_id); v_old text;
begin
  if p_path not like p_owner_id || '/' || t.id || '/%' then perform private.fail('INVALID_PATH', 'Bad storage path'); end if;
  if p_side = 'front' then v_old := t.id_front_path; update public.tenants set id_front_path = p_path where id = t.id;
  elsif p_side = 'back' then v_old := t.id_back_path; update public.tenants set id_back_path = p_path where id = t.id;
  else perform private.fail('INVALID_SIDE', 'Side must be front or back'); end if;
  insert into public.audit_logs (actor_user_id, action, entity_type, entity_id, metadata)
  values (p_owner_id, 'document.upload', 'tenant', t.id::text, jsonb_build_object('side', p_side));
  return v_old;
end $$;

-- Owner asks to view one side: returns the storage path to sign for 5 minutes. Audited.
create function public.id_document_view_path(p_tenant_id uuid, p_side text) returns text
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(private.owner_id(), p_tenant_id); v text;
begin
  v := case p_side when 'front' then t.id_front_path when 'back' then t.id_back_path end;
  if v is null then perform private.not_found(); end if;
  perform private.audit('document.view_link', 'tenant', t.id::text, jsonb_build_object('side', p_side));
  return v;
end $$;

-- Owner deletes one side early; returns the path for the Edge Function to remove from storage.
create function public.delete_id_document(p_tenant_id uuid, p_side text) returns text
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.owned_tenant(private.owner_id(), p_tenant_id); v text;
begin
  v := case p_side when 'front' then t.id_front_path when 'back' then t.id_back_path end;
  if v is null then perform private.not_found(); end if;
  if p_side = 'front' then update public.tenants set id_front_path = null where id = t.id;
  else update public.tenants set id_back_path = null where id = t.id; end if;
  perform private.audit('document.delete', 'tenant', t.id::text, jsonb_build_object('side', p_side));
  return v;
end $$;

-- Service role only: ID images past their retention date. The id-retention Edge Function deletes the files,
-- then calls svc_clear_id_documents.
create function public.svc_expired_id_documents() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('tenantId', id, 'paths', array_remove(array[id_front_path, id_back_path], null))), '[]'::jsonb)
  from public.tenants
  where id_delete_after <= now() and (id_front_path is not null or id_back_path is not null)
$$;

create function public.svc_clear_id_documents(p_tenant_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.tenants set id_front_path = null, id_back_path = null where id = p_tenant_id;
  insert into public.audit_logs (action, entity_type, entity_id) values ('document.retention_purge', 'tenant', p_tenant_id::text);
$$;
