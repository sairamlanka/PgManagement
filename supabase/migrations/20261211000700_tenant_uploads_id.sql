-- The tenant, not the owner, uploads their Aadhaar from their own profile. The owner only enters name,
-- mobile, email and bed, and can then view (5-minute links, audited) or delete the images.

drop function public.id_document_upload_target(uuid, text);
drop function public.svc_set_id_document(uuid, uuid, text, text);

-- Tenant's own ID status for the profile screen.
create function public.my_id_document() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tenants := private.my_tenant();
begin
  return jsonb_build_object(
    'idType', t.id_type,
    'idMasked', case when t.id_last4 is null then null else 'XXXX XXXX ' || t.id_last4 end,
    'hasFront', t.id_front_path is not null,
    'hasBack', t.id_back_path is not null);
end $$;

-- Tenant records the last 4 digits of their Aadhaar (the full number is never stored).
create function public.set_my_id_last4(p_id_last4 text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.my_tenant();
begin
  if p_id_last4 is null or p_id_last4 !~ '^[0-9]{4}$' then perform private.fail('INVALID_ID', 'Enter only the last 4 digits'); end if;
  update public.tenants set id_type = 'AADHAAR', id_last4 = p_id_last4 where id = t.id;
  perform private.audit('tenant.id_last4', 'tenant', t.id::text);
  return public.my_id_document();
end $$;

-- Tenant check before an upload; returns the folder the file must go in.
create function public.my_id_upload_target(p_side text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare t public.tenants := private.my_tenant();
begin
  if p_side not in ('front', 'back') then perform private.fail('INVALID_SIDE', 'Side must be front or back'); end if;
  return jsonb_build_object('folder', t.owner_id || '/' || t.id, 'tenantId', t.id, 'userId', t.user_id);
end $$;

-- Service role only: record the tenant's uploaded file, tell the owner, and return the old path to remove.
create function public.svc_set_id_document(p_user_id uuid, p_side text, p_path text) returns text
language plpgsql security definer set search_path = '' as $$
declare t public.tenants; v_old text; v_name text;
begin
  select * into t from public.tenants where user_id = p_user_id;
  if t.id is null then perform private.not_found(); end if;
  if p_path not like t.owner_id || '/' || t.id || '/%' then perform private.fail('INVALID_PATH', 'Bad storage path'); end if;
  if p_side = 'front' then v_old := t.id_front_path; update public.tenants set id_front_path = p_path where id = t.id;
  elsif p_side = 'back' then v_old := t.id_back_path; update public.tenants set id_back_path = p_path where id = t.id;
  else perform private.fail('INVALID_SIDE', 'Side must be front or back'); end if;
  insert into public.audit_logs (actor_user_id, action, entity_type, entity_id, metadata)
  values (p_user_id, 'document.upload', 'tenant', t.id::text, jsonb_build_object('side', p_side));
  select full_name into v_name from public.profiles where id = p_user_id;
  perform private.notify(t.owner_id, 'ID_UPLOADED', 'Aadhaar uploaded',
    private.short_name(v_name) || ' uploaded the ' || p_side || ' side of their Aadhaar.',
    jsonb_build_object('tenantId', t.id), false, 'id:' || t.id || ':' || p_side || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
  return v_old;
end $$;

-- Tenant views their own upload (5-minute link). Audited.
create function public.my_id_view_path(p_side text) returns text
language plpgsql security definer set search_path = '' as $$
declare t public.tenants := private.my_tenant(); v text;
begin
  v := case p_side when 'front' then t.id_front_path when 'back' then t.id_back_path end;
  if v is null then perform private.not_found(); end if;
  perform private.audit('document.view_link', 'tenant', t.id::text, jsonb_build_object('side', p_side, 'by', 'tenant'));
  return v;
end $$;

-- Removing a bed: clearer message when it can't be removed.
create or replace function public.delete_bed(p_bed_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v public.beds := private.lock_owned_bed(private.owner_id(), p_bed_id);
begin
  if v.status = 'OCCUPIED' then
    perform private.fail('BED_OCCUPIED', 'Someone is staying in this bed. Check them out or move them first.', 409);
  end if;
  if exists (select 1 from public.tenancies where bed_id = v.id) then
    perform private.fail('BED_IN_USE', 'Past tenants stayed in this bed, so it is kept for their records. Mark it Under maintenance to stop using it.', 409);
  end if;
  delete from public.beds where id = v.id;
  perform private.audit('bed.delete', 'bed', v.id::text);
end $$;

revoke all on function public.my_id_document(), public.set_my_id_last4(text), public.my_id_upload_target(text),
  public.my_id_view_path(text), public.svc_set_id_document(uuid, text, text) from public, anon, authenticated;
grant execute on function public.my_id_document(), public.set_my_id_last4(text), public.my_id_upload_target(text),
  public.my_id_view_path(text) to authenticated;
grant execute on function public.svc_set_id_document(uuid, text, text) to service_role;
