-- Internal helpers. The "private" schema is not exposed through the Supabase API.

-- Raises an error the app can show. PostgREST turns SQLSTATE PTxyz into HTTP status xyz; the stable
-- machine-readable code goes in the hint.
create function private.fail(p_code text, p_message text, p_status int default 400)
returns void language plpgsql as $$
begin
  raise exception using errcode = 'PT' || p_status::text, message = p_message, hint = p_code;
end $$;

create function private.not_found() returns void language sql as $$
  select private.fail('NOT_FOUND', 'Not found', 404)
$$;

create function private.audit(p_action text, p_entity_type text default null, p_entity_id text default null, p_metadata jsonb default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.audit_logs (actor_user_id, action, entity_type, entity_id, metadata)
  values (auth.uid(), p_action, p_entity_type, p_entity_id, p_metadata)
$$;

-- ---------- who is calling ----------

-- The signed-in owner's id, or a 403. Disabled accounts are refused everywhere.
create function private.owner_id() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid := auth.uid();
begin
  if v_id is null then perform private.fail('UNAUTHENTICATED', 'Please sign in', 401); end if;
  if not exists (select 1 from public.profiles where id = v_id and role = 'OWNER' and status = 'ACTIVE') then
    perform private.fail('FORBIDDEN', 'This is only for PG owners', 403);
  end if;
  return v_id;
end $$;

-- The signed-in tenant's tenants row, or a 403.
create function private.my_tenant() returns public.tenants
language plpgsql stable security definer set search_path = '' as $$
declare v_t public.tenants;
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in', 401); end if;
  select t.* into v_t from public.tenants t join public.profiles p on p.id = t.user_id
  where t.user_id = auth.uid() and p.status = 'ACTIVE';
  if v_t.id is null then perform private.fail('FORBIDDEN', 'This is only for tenants', 403); end if;
  return v_t;
end $$;

-- ---------- text and money ----------

create function private.normalize_phone(p text) returns text language plpgsql immutable as $$
declare d text := regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g');
begin
  if length(d) = 12 and left(d, 2) = '91' then d := right(d, 10); end if;
  if length(d) = 11 and left(d, 1) = '0' then d := right(d, 10); end if;
  if d !~ '^[6-9][0-9]{9}$' then return null; end if;
  return '+91' || d;
end $$;

-- 150000000 paise -> "₹15,00,000" (Indian digit grouping).
create function private.inr(p bigint) returns text language plpgsql immutable as $$
declare
  r text := (p / 100)::text;
  ps int := (p % 100)::int;
  last3 text := right(r, 3);
  rest text := left(r, greatest(length(r) - 3, 0));
begin
  rest := regexp_replace(rest, '([0-9])(?=([0-9]{2})+$)', '\1,', 'g');
  return '₹' || case when rest <> '' then rest || ',' else '' end || last3
              || case when ps > 0 then '.' || lpad(ps::text, 2, '0') else '' end;
end $$;

-- "Ravi Kumar" -> "Ravi K." : the minimum needed to recognise a roommate.
create function private.short_name(p text) returns text language plpgsql immutable as $$
declare parts text[] := regexp_split_to_array(trim(p), '\s+');
begin
  if array_length(parts, 1) > 1 then
    return parts[1] || ' ' || upper(left(parts[array_length(parts, 1)], 1)) || '.';
  end if;
  return parts[1];
end $$;

-- Unambiguous random code (no 0/O/1/I) from a cryptographic source.
create function private.random_code(n int) returns text language plpgsql volatile as $$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  b bytea := extensions.gen_random_bytes(n);
  s text := '';
begin
  for i in 0 .. n - 1 loop
    s := s || substr(alphabet, (get_byte(b, i) % 32) + 1, 1);
  end loop;
  return s;
end $$;

-- Percent-encodes a value for a URL query string (UTF-8, unreserved characters kept).
create function private.urlencode(p text) returns text language plpgsql immutable as $$
declare
  out text := '';
  ch text;
  b bytea;
begin
  for i in 1 .. coalesce(length(p), 0) loop
    ch := substr(p, i, 1);
    if ch ~ '[A-Za-z0-9._~-]' then
      out := out || ch;
    else
      b := convert_to(ch, 'UTF8');
      for j in 0 .. length(b) - 1 loop
        out := out || '%' || upper(lpad(to_hex(get_byte(b, j)), 2, '0'));
      end loop;
    end if;
  end loop;
  return out;
end $$;

-- ---------- rent periods (calendar months in India time, "YYYY-MM") ----------

create function private.today_ist() returns date language sql stable as $$
  select (now() at time zone 'Asia/Kolkata')::date
$$;

create function private.current_period() returns text language sql stable as $$
  select to_char(private.today_ist(), 'YYYY-MM')
$$;

create function private.period_start(p text) returns date language sql immutable as $$
  select to_date(p || '-01', 'YYYY-MM-DD')
$$;

create function private.period_end(p text) returns date language sql immutable as $$
  select (private.period_start(p) + interval '1 month' - interval '1 day')::date
$$;

create function private.period_label(p text) returns text language sql immutable as $$
  select to_char(private.period_start(p), 'Mon YYYY')
$$;

create function private.short_date(d date) returns text language sql immutable as $$
  select to_char(d, 'FMDD Mon')
$$;

-- Rent for a tenancy in a month, in paise. The joining and check-out months are prorated by day and rounded
-- to the rupee; every other month is the full rent.
create function private.rent_for_period(p_monthly bigint, p_period text, p_joining date, p_checkout date)
returns bigint language plpgsql immutable as $$
declare
  s date := private.period_start(p_period);
  e date := private.period_end(p_period);
  days int := extract(day from private.period_end(p_period))::int;
  f date := greatest(p_joining, s);
  t date := least(coalesce(p_checkout, e), e);
  occupied int;
  paise bigint;
begin
  if t < f then return 0; end if;
  occupied := (t - f) + 1;
  if occupied >= days then return p_monthly; end if;
  paise := (p_monthly * occupied) / days;
  return ((paise + 50) / 100) * 100;
end $$;

-- "A", "B", ... "Z", "AA", "AB", ...
create function private.bed_label(p_index int) returns text language plpgsql immutable as $$
declare n int := p_index; s text := '';
begin
  loop
    s := chr(65 + (n % 26)) || s;
    n := n / 26 - 1;
    exit when n < 0;
  end loop;
  return s;
end $$;

-- ---------- accounts ----------

-- Creates the profile for every new Supabase Auth user. Owners sign up themselves (active straight away);
-- tenants are created by the invite-tenant Edge Function with role "tenant" and stay INVITED until they set
-- a password and accept the privacy notice.
create function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}');
  v_role public.user_role := case when v_meta ->> 'role' = 'tenant' then 'TENANT' else 'OWNER' end;
  v_phone text := private.normalize_phone(v_meta ->> 'phone');
  v_name text := nullif(trim(v_meta ->> 'full_name'), '');
begin
  if v_phone is null then raise exception 'A valid Indian mobile number is required'; end if;
  if v_name is null then raise exception 'Full name is required'; end if;
  insert into public.profiles (id, role, full_name, email, phone, status)
  values (new.id, v_role, v_name, lower(new.email), v_phone,
          case when v_role = 'OWNER' then 'ACTIVE' else 'INVITED' end::public.account_status);
  if v_role = 'OWNER' then
    insert into public.owner_profiles (user_id, business_name) values (new.id, nullif(trim(v_meta ->> 'business_name'), ''));
  end if;
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
for each row execute function private.handle_new_user();
