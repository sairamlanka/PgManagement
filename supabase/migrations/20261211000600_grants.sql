-- Who may call what. Nothing is callable by signed-out users. Signed-in users get the app functions (each
-- of which checks role and ownership itself). svc_* functions are for Edge Functions using the service role.

revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig, p.proname
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
  loop
    if f.proname like 'svc\_%' then
      execute format('grant execute on function %s to service_role', f.sig);
    else
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;

-- Storage: the "id-documents" bucket is private and has no access policies for app users at all.
-- Uploads, signed 5-minute view links and deletions go through the id-document Edge Function.
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('id-documents', 'id-documents', false, 5242880, array['image/jpeg', 'image/png', 'application/pdf'])
    on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;
  end if;
end $$;
