-- Notifications, reminders and scheduled jobs.

-- Adds an inbox row. Delivery (push to each device, and email when asked) happens in the
-- deliver-notification Edge Function, triggered below. Returns 1 if created, 0 if the dedupe key already
-- exists (a reminder that was already sent).
create function private.notify(p_user_id uuid, p_type text, p_title text, p_body text,
                               p_data jsonb default '{}', p_email boolean default false, p_dedupe_key text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  insert into public.notifications (user_id, type, title, body, data, send_email, dedupe_key)
  values (p_user_id, p_type, p_title, p_body, coalesce(p_data, '{}'), coalesce(p_email, false), p_dedupe_key)
  on conflict (user_id, dedupe_key) do nothing
  returning id into v_id;
  return case when v_id is null then 0 else 1 end;
end $$;

-- After each new notification, ask the Edge Function to deliver it (via pg_net, asynchronously, so a slow
-- push service never holds up a payment). Does nothing until the settings are filled in after deploy.
create function private.dispatch_notification() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_url text; v_secret text;
begin
  select value into v_url from private.settings where key = 'functions_url';
  select value into v_secret from private.settings where key = 'webhook_secret';
  if v_url is null or v_secret is null or not exists (select 1 from pg_extension where extname = 'pg_net') then
    return new;
  end if;
  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
  using v_url || '/deliver-notification',
        jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret),
        jsonb_build_object('id', new.id);
  return new;
end $$;

create trigger on_notification_created after insert on public.notifications
for each row execute function private.dispatch_notification();

-- ---------- inbox ----------

create function public.my_notifications(p_before timestamptz default null, p_limit int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_items jsonb;
begin
  if v_user is null then perform private.fail('UNAUTHENTICATED', 'Please sign in', 401); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'type', n.type, 'title', n.title, 'body', n.body, 'data', n.data,
           'read', n.read_at is not null, 'createdAt', n.created_at) order by n.created_at desc), '[]'::jsonb)
  into v_items
  from (select * from public.notifications where user_id = v_user and (p_before is null or created_at < p_before)
        order by created_at desc limit least(greatest(coalesce(p_limit, 30), 1), 100)) n;
  return jsonb_build_object(
    'unread', (select count(*) from public.notifications where user_id = v_user and read_at is null),
    'items', v_items,
    'nextBefore', v_items -> -1 ->> 'createdAt');
end $$;

create function public.unread_notification_count() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('unread', count(*)) from public.notifications where user_id = auth.uid() and read_at is null
$$;

create function public.mark_notification_read(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications set read_at = coalesce(read_at, now()) where id = p_id and user_id = auth.uid();
  if not found then perform private.not_found(); end if;
end $$;

create function public.mark_all_notifications_read() returns void
language sql security definer set search_path = '' as $$
  update public.notifications set read_at = now() where user_id = auth.uid() and read_at is null
$$;

-- A device token belongs to one user: signing in on a shared phone moves it to the new user.
create function public.register_device(p_fcm_token text, p_platform text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not exists (select 1 from public.profiles where id = auth.uid() and status <> 'DISABLED') then
    perform private.fail('UNAUTHENTICATED', 'Please sign in', 401);
  end if;
  if length(coalesce(p_fcm_token, '')) not between 20 and 4096 or p_platform not in ('android', 'ios') then
    perform private.fail('INVALID_DEVICE', 'Invalid device token');
  end if;
  insert into public.device_tokens (user_id, fcm_token, platform) values (auth.uid(), p_fcm_token, p_platform)
  on conflict (fcm_token) do update set user_id = excluded.user_id, platform = excluded.platform, last_seen_at = now();
end $$;

create function public.remove_device(p_fcm_token text) returns void
language sql security definer set search_path = '' as $$
  delete from public.device_tokens where user_id = auth.uid() and fcm_token = p_fcm_token
$$;

-- For the deliver-notification Edge Function (service role only).
create function public.svc_notification_delivery(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'title', n.title, 'body', n.body, 'type', n.type, 'data', n.data, 'sendEmail', n.send_email and u.status = 'ACTIVE',
    'email', u.email, 'active', u.status <> 'DISABLED',
    'tokens', coalesce((select jsonb_agg(d.fcm_token) from public.device_tokens d where d.user_id = u.id), '[]'::jsonb))
  from public.notifications n join public.profiles u on u.id = n.user_id where n.id = p_id
$$;

create function public.svc_remove_device_tokens(p_tokens text[]) returns void
language sql security definer set search_path = '' as $$
  delete from public.device_tokens where fcm_token = any (p_tokens)
$$;

-- For phone-number sign-in (phone-login Edge Function, service role only): the email to sign in with.
create function public.svc_email_for_phone(p_phone text) returns text
language sql stable security definer set search_path = '' as $$
  select email from public.profiles where phone = private.normalize_phone(p_phone) and status <> 'DISABLED'
$$;

-- ---------- reminders ----------

-- Daily rent reminders. Ranges, not exact days, so a missed run still sends; the dedupe key stops repeats.
-- Rent already waiting for the owner's confirmation is skipped.
create function private.send_due_reminders() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := private.today_ist();
  sent int := 0;
  st record;
  i record;
begin
  for st in select * from (values
      ('D-3', 'invoice.due_soon', 1, 3, false),
      ('D0', 'invoice.due_today', 0, 0, true),
      ('D+1', 'invoice.overdue', -6, -1, true),
      ('D+7', 'invoice.overdue', -30, -7, true)) as s(key, type, f, t, email) loop
    for i in select inv.*, t.user_id from public.invoices inv join public.tenants t on t.id = inv.tenant_id
             join public.profiles u on u.id = t.user_id
             where inv.status in ('UNPAID', 'PARTIAL') and u.status = 'ACTIVE'
               and inv.due_date between v_today + st.f and v_today + st.t
               and not exists (select 1 from public.payment_order_items it join public.payment_orders o on o.id = it.order_id
                               where it.invoice_id = inv.id and o.status = 'AWAITING_CONFIRMATION') loop
      sent := sent + private.notify(i.user_id, st.type,
        case st.key
          when 'D-3' then format('Rent for %s is due soon', private.period_label(i.period))
          when 'D0' then format('Rent for %s is due today', private.period_label(i.period))
          when 'D+1' then format('Rent for %s is overdue', private.period_label(i.period))
          else format('Rent for %s is a week overdue', private.period_label(i.period)) end,
        case st.key
          when 'D-3' then format('%s is due on %s.', private.inr(i.amount_due - i.amount_paid), private.short_date(i.due_date))
          when 'D0' then format('%s is due today. Pay in the app to avoid a late reminder.', private.inr(i.amount_due - i.amount_paid))
          when 'D+1' then format('%s was due on %s. Please pay as soon as you can.', private.inr(i.amount_due - i.amount_paid), private.short_date(i.due_date))
          else format('%s has been due since %s. Please pay or talk to your PG owner.', private.inr(i.amount_due - i.amount_paid), private.short_date(i.due_date)) end,
        jsonb_build_object('invoiceId', i.id), st.email, 'due:' || i.id || ':' || st.key);
    end loop;
  end loop;
  return sent;
end $$;

-- Owners with UPI payments submitted more than 12 hours ago and not yet confirmed or rejected. Once a day.
create function private.send_owner_pending_reminders() returns int
language plpgsql security definer set search_path = '' as $$
declare g record; sent int := 0; v_day text := private.today_ist()::text;
begin
  for g in select owner_id, count(*) as n, sum(amount_total)::bigint as total from public.payment_orders
           where status = 'AWAITING_CONFIRMATION' and utr_submitted_at < now() - interval '12 hours' group by owner_id loop
    sent := sent + private.notify(g.owner_id, 'payments.pending_reminder',
      format('%s payment%s waiting for you', g.n, case when g.n = 1 then '' else 's' end),
      format('Tenants say they paid %s by UPI. Check your bank app and confirm, so their rent shows as paid.', private.inr(g.total)),
      '{}'::jsonb, true, 'pending:' || v_day);
  end loop;
  return sent;
end $$;

-- ---------- jobs ----------

create function private.job_monthly_invoices() returns int language sql security definer set search_path = '' as $$
  select private.generate_invoices(private.current_period())
$$;

create function private.job_daily_reminders() returns int language sql security definer set search_path = '' as $$
  select private.send_due_reminders() + private.send_owner_pending_reminders()
$$;

-- Calls the id-retention Edge Function, which deletes expired Aadhaar images from storage.
create function private.job_id_retention() returns void
language plpgsql security definer set search_path = '' as $$
declare v_url text; v_secret text;
begin
  select value into v_url from private.settings where key = 'functions_url';
  select value into v_secret from private.settings where key = 'webhook_secret';
  if v_url is null or v_secret is null then return; end if;
  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
  using v_url || '/id-retention', jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret), '{}'::jsonb;
end $$;

-- pg_cron runs in UTC. India is UTC+5:30.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('monthly-invoices', '0 19 * * *', 'select private.job_monthly_invoices()');   -- 00:30 IST daily catch-up
    perform cron.schedule('daily-reminders', '30 4 * * *', 'select private.job_daily_reminders()');     -- 10:00 IST
    perform cron.schedule('expire-orders', '15 * * * *', 'select private.expire_stale_orders()');       -- hourly
    perform cron.schedule('id-retention', '30 21 * * *', 'select private.job_id_retention()');          -- 03:00 IST
  end if;
  if exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net;
  end if;
end $$;
