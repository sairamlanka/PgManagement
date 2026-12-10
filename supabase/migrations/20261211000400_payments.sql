-- Direct-to-owner UPI payments. Money goes from the tenant's UPI app straight to the owner's own UPI ID; no
-- gateway and no commission. An invoice becomes PAID only when the owner confirms the money arrived; the
-- tenant's UTR alone never marks anything paid.

-- UPI deep link (NPCI "upi://pay" format).
create function private.upi_url(p_vpa text, p_name text, p_amount bigint, p_ref text) returns text
language sql immutable as $$
  select 'upi://pay?pa=' || private.urlencode(p_vpa) || '&pn=' || private.urlencode(left(p_name, 50))
      || '&am=' || (p_amount / 100)::text || '.' || lpad((p_amount % 100)::text, 2, '0')
      || '&cu=INR&tn=' || private.urlencode(left('Rent ' || p_ref, 50)) || '&tr=' || private.urlencode(p_ref)
$$;

-- Order items. Owners see full names and rooms; a payer sees only a short name for other tenants' rent.
create function private.order_items_json(p_order uuid, p_for_owner boolean, p_viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'invoiceId', it.invoice_id, 'period', i.period, 'amountPaise', it.amount, 'isSelf', t.user_id = p_viewer,
      'beneficiaryName', case when p_for_owner or t.user_id = p_viewer then u.full_name else private.short_name(u.full_name) end)
    || case when p_for_owner then jsonb_build_object('tenantId', t.id, 'room', r.room_number, 'bed', b.label, 'invoiceNo', i.invoice_no)
            else '{}'::jsonb end
    order by i.period, u.full_name), '[]'::jsonb)
  from public.payment_order_items it join public.invoices i on i.id = it.invoice_id
  join public.tenants t on t.id = i.tenant_id join public.profiles u on u.id = t.user_id
  join public.tenancies ty on ty.id = i.tenancy_id join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
  where it.order_id = p_order
$$;

create function private.order_for_payer_json(o public.payment_orders) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', o.id, 'reference', o.reference, 'status', o.status, 'amountTotalPaise', o.amount_total,
    'payeeVpa', o.payee_vpa, 'payeeName', coalesce(p.upi_payee_name, p.name),
    'upiUrl', private.upi_url(o.payee_vpa, coalesce(p.upi_payee_name, p.name), o.amount_total, o.reference),
    'utr', o.utr, 'rejectReason', o.reject_reason, 'expiresAt', o.expires_at, 'createdAt', o.created_at,
    'items', private.order_items_json(o.id, false, o.payer_user_id))
  from public.properties p where p.id = o.property_id
$$;

create function private.order_for_owner_json(o public.payment_orders) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', o.id, 'reference', o.reference, 'status', o.status, 'amountTotalPaise', o.amount_total,
    'payeeVpa', o.payee_vpa, 'utr', o.utr, 'utrSubmittedAt', o.utr_submitted_at, 'rejectReason', o.reject_reason,
    'createdAt', o.created_at, 'payerName', u.full_name, 'payerPhone', u.phone,
    'items', private.order_items_json(o.id, true, null),
    'payment', (select jsonb_build_object('amountReceivedPaise', pm.amount_received, 'confirmedAt', pm.confirmed_at, 'note', pm.note)
                from public.payments pm where pm.order_id = o.id))
  from public.profiles u where u.id = o.payer_user_id
$$;

create function private.apply_to_invoice(p_invoice uuid, p_amount bigint) returns void
language sql security definer set search_path = '' as $$
  update public.invoices set amount_paid = amount_paid + p_amount,
    status = case when amount_paid + p_amount >= amount_due then 'PAID' else 'PARTIAL' end::public.invoice_status
  where id = p_invoice
$$;

-- ---------- tenant side ----------

-- Finds another tenant of the same PG owner to pay for, by exact mobile number or tenant ID. Returns only what
-- is needed to pay: a short name, the PG name and open amounts.
create function public.lookup_payee(p_phone text default null, p_code text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant(); target public.tenants; v_phone text := private.normalize_phone(p_phone);
begin
  if v_phone is null and nullif(trim(p_code), '') is null then
    perform private.fail('LOOKUP_REQUIRED', 'Enter a mobile number or tenant ID');
  end if;
  -- Slow down guessing: at most 20 lookups an hour per tenant.
  if (select count(*) from public.audit_logs where actor_user_id = me.user_id and action = 'payee.lookup'
      and created_at > now() - interval '1 hour') >= 20 then
    perform private.fail('TOO_MANY_LOOKUPS', 'Too many searches. Try again in an hour.', 429);
  end if;
  select t.* into target from public.tenants t join public.profiles u on u.id = t.user_id
  where t.owner_id = me.owner_id and t.id <> me.id and u.status <> 'DISABLED'
    and ((v_phone is not null and u.phone = v_phone) or (v_phone is null and t.tenant_code = upper(trim(p_code))));
  perform private.audit('payee.lookup', null, null, jsonb_build_object('found', target.id is not null));
  if target.id is null then
    perform private.fail('PAYEE_NOT_FOUND', 'No tenant in your PG matches that mobile number or tenant ID', 404);
  end if;
  return (
    select jsonb_build_object(
      'displayName', private.short_name(u.full_name),
      'propertyName', (select p.name from public.invoices i join public.properties p on p.id = i.property_id
                       where i.tenant_id = target.id and i.status in ('UNPAID', 'PARTIAL') order by i.period limit 1),
      'outstandingPaise', coalesce((select sum(amount_due - amount_paid) from public.invoices
                                    where tenant_id = target.id and status in ('UNPAID', 'PARTIAL')), 0),
      'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'period', i.period,
                              'outstandingPaise', i.amount_due - i.amount_paid, 'dueDate', i.due_date) order by i.period)
                            from public.invoices i where i.tenant_id = target.id and i.status in ('UNPAID', 'PARTIAL')), '[]'::jsonb))
    from public.profiles u where u.id = target.user_id
  );
end $$;

-- Opens a payment for one or more invoices (own and/or other tenants'). Amounts come from the database, never
-- the app. Invoices are locked so two people can't pay the same rent at once. The idempotency key makes a
-- double tap return the same order.
create function public.create_payment_order(p_invoice_ids uuid[], p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me public.tenants := private.my_tenant();
  v_key text := trim(coalesce(p_idempotency_key, ''));
  v_order public.payment_orders;
  v_count int;
  v_vpas int;
  v_prop public.properties;
  v_total bigint;
begin
  if v_key !~ '^[A-Za-z0-9_-]{8,64}$' then
    perform private.fail('IDEMPOTENCY_KEY_REQUIRED', 'A request key (8-64 characters) is required');
  end if;
  if coalesce(array_length(p_invoice_ids, 1), 0) not between 1 and 20 then
    perform private.fail('INVALID_INVOICES', 'Choose between 1 and 20 bills to pay');
  end if;
  select * into v_order from public.payment_orders where payer_user_id = me.user_id and idempotency_key = v_key;
  if v_order.id is not null then return private.order_for_payer_json(v_order); end if;

  perform 1 from public.invoices where id = any (p_invoice_ids) order by id for update;
  -- A request with the same key may have finished while we waited for the locks.
  select * into v_order from public.payment_orders where payer_user_id = me.user_id and idempotency_key = v_key;
  if v_order.id is not null then return private.order_for_payer_json(v_order); end if;

  select count(*) into v_count from public.invoices where id = any (p_invoice_ids) and owner_id = me.owner_id;
  -- Unknown ids and other owners' invoices look the same.
  if v_count <> (select count(distinct x) from unnest(p_invoice_ids) x) then perform private.not_found(); end if;
  if exists (select 1 from public.invoices where id = any (p_invoice_ids) and status not in ('UNPAID', 'PARTIAL')) then
    perform private.fail('INVOICE_NOT_OPEN', 'One of these bills is already paid', 409);
  end if;
  if exists (select 1 from public.payment_order_items it join public.payment_orders o on o.id = it.order_id
             where it.invoice_id = any (p_invoice_ids)
               and (o.status = 'AWAITING_CONFIRMATION' or (o.status = 'CREATED' and o.expires_at > now()))) then
    perform private.fail('INVOICE_IN_PAYMENT', 'A payment for one of these bills is already in progress', 409);
  end if;
  select count(distinct coalesce(p.upi_vpa, '')) into v_vpas
  from public.invoices i join public.properties p on p.id = i.property_id where i.id = any (p_invoice_ids);
  select p.* into v_prop from public.invoices i join public.properties p on p.id = i.property_id
  where i.id = any (p_invoice_ids) limit 1;
  if v_vpas > 1 then perform private.fail('MULTIPLE_PAYEES', 'These rents go to different UPI IDs. Pay them separately.'); end if;
  if v_prop.upi_vpa is null then perform private.fail('UPI_NOT_SET', 'Your PG owner has not added a UPI ID yet'); end if;

  select sum(amount_due - amount_paid) into v_total from public.invoices where id = any (p_invoice_ids);
  insert into public.payment_orders (reference, payer_user_id, owner_id, property_id, amount_total, payee_vpa, idempotency_key, expires_at)
  values ('PG' || private.random_code(8), me.user_id, me.owner_id, v_prop.id, v_total, v_prop.upi_vpa, v_key, now() + interval '30 minutes')
  returning * into v_order;
  insert into public.payment_order_items (order_id, invoice_id, beneficiary_tenant_id, amount)
  select v_order.id, i.id, i.tenant_id, i.amount_due - i.amount_paid from public.invoices i where i.id = any (p_invoice_ids);
  perform private.audit('payment.order_created', 'payment_order', v_order.id::text,
    jsonb_build_object('invoices', v_count, 'amountPaise', v_total));
  return private.order_for_payer_json(v_order);
end $$;

create function public.payment_order(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant(); v public.payment_orders;
begin
  select * into v from public.payment_orders where id = p_id and payer_user_id = me.user_id;
  if v.id is null then perform private.not_found(); end if;
  return private.order_for_payer_json(v);
end $$;

create function public.my_payment_orders() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant();
begin
  return coalesce((select jsonb_agg(private.order_for_payer_json(o) order by o.created_at desc)
                   from (select * from public.payment_orders where payer_user_id = me.user_id order by created_at desc limit 50) o),
                  '[]'::jsonb);
end $$;

-- Tenant adds the 12-digit UPI reference after paying; the owner is then asked to confirm.
create function public.submit_utr(p_order_id uuid, p_utr text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant(); v public.payment_orders; v_utr text := regexp_replace(coalesce(p_utr, ''), '\s', '', 'g');
  v_name text;
begin
  if v_utr !~ '^[0-9]{12}$' then perform private.fail('INVALID_UTR', 'The UPI reference (UTR) is the 12-digit number in your UPI app'); end if;
  select * into v from public.payment_orders where id = p_order_id and payer_user_id = me.user_id for update;
  if v.id is null then perform private.not_found(); end if;
  if v.status not in ('CREATED', 'AWAITING_CONFIRMATION', 'EXPIRED') then
    perform private.fail('ORDER_CLOSED', 'This payment has already been confirmed or rejected', 409);
  end if;
  if exists (select 1 from public.payment_orders where owner_id = v.owner_id and utr = v_utr and id <> v.id) then
    perform private.fail('DUPLICATE_UTR', 'This UPI reference has already been used for another payment', 409);
  end if;
  update public.payment_orders set utr = v_utr, utr_submitted_at = now(), status = 'AWAITING_CONFIRMATION'
  where id = v.id returning * into v;
  perform private.audit('payment.utr_submitted', 'payment_order', v.id::text);
  select full_name into v_name from public.profiles where id = me.user_id;
  perform private.notify(v.owner_id, 'payment.awaiting_confirmation', 'Payment to confirm',
    format('%s says they paid %s by UPI. Check your bank app, then confirm it.', private.short_name(v_name), private.inr(v.amount_total)),
    jsonb_build_object('orderId', v.id));
  return private.order_for_payer_json(v);
end $$;

create function public.cancel_payment_order(p_order_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant();
begin
  update public.payment_orders set status = 'EXPIRED' where id = p_order_id and payer_user_id = me.user_id and status = 'CREATED';
  if not found then perform private.fail('ORDER_CLOSED', 'Only a payment you have not submitted can be cancelled', 409); end if;
  perform private.audit('payment.order_cancelled', 'payment_order', p_order_id::text);
end $$;

-- Payments the tenant made (for anyone) and payments made for them.
create function public.tenant_payment_history() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare me public.tenants := private.my_tenant();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'receiptId', rc.id, 'receiptNo', rc.receipt_no, 'period', i.period, 'amountPaise', rc.amount,
      'paidAt', pm.confirmed_at, 'method', pm.method,
      'utr', case when rc.payer_user_id = me.user_id then pm.utr end,
      'direction', case when rc.beneficiary_tenant_id = me.id and rc.payer_user_id = me.user_id then 'SELF'
                        when rc.payer_user_id = me.user_id then 'PAID_FOR_OTHER' else 'PAID_FOR_ME' end,
      -- Only a short name of the other person.
      'otherParty', case when rc.beneficiary_tenant_id = me.id and rc.payer_user_id = me.user_id then null
                         when rc.payer_user_id = me.user_id then private.short_name(bu.full_name)
                         else private.short_name(pu.full_name) end
    ) order by rc.created_at desc)
    from (select * from public.receipts where beneficiary_tenant_id = me.id or payer_user_id = me.user_id
          order by created_at desc limit 100) rc
    join public.invoices i on i.id = rc.invoice_id join public.payments pm on pm.id = rc.payment_id
    join public.tenants bt on bt.id = rc.beneficiary_tenant_id join public.profiles bu on bu.id = bt.user_id
    left join public.profiles pu on pu.id = rc.payer_user_id
  ), '[]'::jsonb);
end $$;

-- Everything needed to draw a receipt PDF in the app. Only the owner, the payer or the tenant it is for.
create function public.receipt_details(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  select jsonb_build_object(
    'receiptNo', rc.receipt_no, 'issuedAt', rc.created_at, 'propertyName', p.name,
    'propertyAddress', p.address || ', ' || p.city, 'ownerName', coalesce(op.business_name, ou.full_name),
    'tenantName', bu.full_name, 'roomBed', 'Room ' || r.room_number || ', Bed ' || b.label,
    'period', i.period, 'invoiceNo', i.invoice_no, 'amountPaise', rc.amount, 'method', pm.method, 'utr', pm.utr,
    'paidBy', case when rc.payer_user_id is not null and rc.payer_user_id <> bu.id then private.short_name(pu.full_name) end)
  into v
  from public.receipts rc join public.invoices i on i.id = rc.invoice_id join public.payments pm on pm.id = rc.payment_id
  join public.tenancies ty on ty.id = i.tenancy_id join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
  join public.properties p on p.id = r.property_id join public.owner_profiles op on op.user_id = i.owner_id
  join public.profiles ou on ou.id = i.owner_id join public.tenants bt on bt.id = rc.beneficiary_tenant_id
  join public.profiles bu on bu.id = bt.user_id left join public.profiles pu on pu.id = rc.payer_user_id
  join public.profiles me on me.id = auth.uid() and me.status = 'ACTIVE'
  where rc.id = p_id and auth.uid() in (i.owner_id, rc.payer_user_id, bt.user_id);
  if v is null then perform private.not_found(); end if;
  perform private.audit('receipt.view', 'receipt', p_id::text);
  return v;
end $$;

-- ---------- owner side ----------

create function public.owner_payment_orders(p_status public.order_status default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  return coalesce((
    select jsonb_agg(private.order_for_owner_json(o) order by o.utr_submitted_at desc nulls last, o.created_at desc)
    from (select * from public.payment_orders where owner_id = v_owner
            and (case when p_status is null then status in ('AWAITING_CONFIRMATION', 'CREATED') else status = p_status end)
          order by created_at desc limit 200) o
  ), '[]'::jsonb);
end $$;

-- Owner confirms the money arrived. One transaction: lock the order and its invoices, record the payment,
-- apply it to each invoice in turn, one receipt per invoice. Confirming twice changes nothing.
create function public.confirm_payment(p_order_id uuid, p_amount_received_paise bigint default null, p_utr text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_owner uuid := private.owner_id();
  o public.payment_orders;
  v_utr text := nullif(regexp_replace(coalesce(p_utr, ''), '\s', '', 'g'), '');
  v_received bigint;
  v_remaining bigint;
  v_payment uuid;
  v_applied bigint;
  itm record;
  v_payer text;
  rec record;
begin
  select * into o from public.payment_orders where id = p_order_id and owner_id = v_owner for update;
  if o.id is null then perform private.not_found(); end if;
  if o.status = 'CONFIRMED' then return private.order_for_owner_json(o); end if;
  if o.status = 'REJECTED' then perform private.fail('ORDER_REJECTED', 'This payment was rejected', 409); end if;
  if v_utr is not null and v_utr !~ '^[0-9]{12}$' then perform private.fail('INVALID_UTR', 'The UTR is a 12-digit number'); end if;
  if v_utr is not null and o.utr is not null and v_utr <> o.utr then
    perform private.fail('UTR_MISMATCH', 'The tenant entered a different UPI reference');
  end if;
  if o.utr is null and v_utr is not null then
    if exists (select 1 from public.payment_orders where owner_id = v_owner and utr = v_utr and id <> o.id) then
      perform private.fail('DUPLICATE_UTR', 'This UPI reference has already been used for another payment', 409);
    end if;
    update public.payment_orders set utr = v_utr where id = o.id returning * into o;
  end if;
  v_received := coalesce(p_amount_received_paise, o.amount_total);
  if v_received <= 0 or v_received > 100000000 then perform private.fail('INVALID_AMOUNT', 'Enter the amount you received'); end if;

  perform 1 from public.invoices i join public.payment_order_items it on it.invoice_id = i.id
  where it.order_id = o.id order by i.id for update of i;

  insert into public.payments (order_id, owner_id, amount_received, method, utr, note, confirmed_by_user_id)
  values (o.id, v_owner, v_received, 'UPI', o.utr, case when o.utr is null then 'Confirmed without UTR' end, v_owner)
  returning id into v_payment;

  v_remaining := v_received;
  for itm in select it.*, i.period, i.status as inv_status, i.amount_due - i.amount_paid as outstanding
            from public.payment_order_items it join public.invoices i on i.id = it.invoice_id
            where it.order_id = o.id order by i.period, it.id loop
    exit when v_remaining <= 0;
    v_applied := least(v_remaining, itm.amount, case when itm.inv_status = 'VOID' then 0 else itm.outstanding end);
    continue when v_applied <= 0;
    perform private.apply_to_invoice(itm.invoice_id, v_applied);
    insert into public.receipts (receipt_no, invoice_id, payment_id, beneficiary_tenant_id, payer_user_id, amount)
    values ('RCT-' || replace(itm.period, '-', '') || '-' || private.random_code(6), itm.invoice_id, v_payment,
            itm.beneficiary_tenant_id, o.payer_user_id, v_applied);
    v_remaining := v_remaining - v_applied;
  end loop;
  if v_remaining > 0 then
    update public.payments set note = concat_ws('. ', note, format('Excess of %s not applied to any bill', private.inr(v_remaining)))
    where id = v_payment;
  end if;
  update public.payment_orders set status = 'CONFIRMED' where id = o.id returning * into o;
  perform private.audit('payment.confirmed', 'payment_order', o.id::text, jsonb_build_object(
    'paymentId', v_payment, 'receivedPaise', v_received, 'expectedPaise', o.amount_total, 'unappliedPaise', v_remaining,
    'withUtr', o.utr is not null));

  -- Tell the payer, and each tenant whose rent they covered.
  perform private.notify(o.payer_user_id, 'payment.confirmed', 'Payment confirmed',
    format('Your PG owner confirmed %s. Your receipt is ready.', private.inr(v_received)), jsonb_build_object('orderId', o.id), true);
  select full_name into v_payer from public.profiles where id = o.payer_user_id;
  for rec in select t.user_id, string_agg(private.period_label(i.period), ', ' order by i.period) as periods
             from public.payment_order_items it join public.invoices i on i.id = it.invoice_id join public.tenants t on t.id = i.tenant_id
             where it.order_id = o.id and t.user_id <> o.payer_user_id group by t.user_id loop
    perform private.notify(rec.user_id, 'payment.confirmed', 'Your rent was paid',
      format('%s paid your rent for %s. Your receipt is ready.', private.short_name(v_payer), rec.periods),
      jsonb_build_object('orderId', o.id), true);
  end loop;
  return private.order_for_owner_json(o);
end $$;

create function public.reject_payment(p_order_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); o public.payment_orders; v_reason text := nullif(trim(p_reason), '');
begin
  if v_reason is null or length(v_reason) > 200 then perform private.fail('REASON_REQUIRED', 'Say briefly why (up to 200 characters)'); end if;
  select * into o from public.payment_orders where id = p_order_id and owner_id = v_owner for update;
  if o.id is null then perform private.not_found(); end if;
  if o.status not in ('AWAITING_CONFIRMATION', 'CREATED') then
    perform private.fail('ORDER_CLOSED', 'Only a pending payment can be rejected', 409);
  end if;
  update public.payment_orders set status = 'REJECTED', reject_reason = v_reason where id = o.id returning * into o;
  perform private.audit('payment.rejected', 'payment_order', o.id::text, jsonb_build_object('reason', v_reason));
  perform private.notify(o.payer_user_id, 'payment.rejected', 'Payment not confirmed',
    format('Your PG owner couldn''t confirm your payment of %s. Reason: %s. Please check with them.', private.inr(o.amount_total), v_reason),
    jsonb_build_object('orderId', o.id), true);
  return private.order_for_owner_json(o);
end $$;

-- Owner records cash, a bank transfer or a UPI payment made outside the app.
create function public.record_offline_payment(p_invoice_id uuid, p_amount_paise bigint, p_method public.payment_method,
                                              p_reference text default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id(); i public.invoices; v_payment uuid; v_receipt uuid; v_user uuid;
begin
  select * into i from public.invoices where id = p_invoice_id and owner_id = v_owner for update;
  if i.id is null then perform private.not_found(); end if;
  if i.status not in ('UNPAID', 'PARTIAL') or i.amount_due - i.amount_paid <= 0 then
    perform private.fail('INVOICE_NOT_OPEN', 'This bill is already paid', 409);
  end if;
  if p_amount_paise is null or p_amount_paise <= 0 then perform private.fail('INVALID_AMOUNT', 'Enter the amount received'); end if;
  if p_amount_paise > i.amount_due - i.amount_paid then
    perform private.fail('AMOUNT_TOO_HIGH', 'Amount is more than what is due on this bill');
  end if;
  select user_id into v_user from public.tenants where id = i.tenant_id;
  insert into public.payments (owner_id, amount_received, method, utr, note, confirmed_by_user_id)
  values (v_owner, p_amount_paise, p_method, nullif(trim(p_reference), ''), concat_ws('. ', 'Recorded by owner', nullif(trim(p_note), '')), v_owner)
  returning id into v_payment;
  perform private.apply_to_invoice(i.id, p_amount_paise);
  insert into public.receipts (receipt_no, invoice_id, payment_id, beneficiary_tenant_id, payer_user_id, amount)
  values ('RCT-' || replace(i.period, '-', '') || '-' || private.random_code(6), i.id, v_payment, i.tenant_id, v_user, p_amount_paise)
  returning id into v_receipt;
  perform private.audit('payment.recorded_offline', 'invoice', i.id::text,
    jsonb_build_object('method', p_method, 'amountPaise', p_amount_paise, 'paymentId', v_payment));
  perform private.notify(v_user, 'payment.recorded', 'Payment received',
    format('Your PG owner recorded %s %s for %s rent. Your receipt is ready.', private.inr(p_amount_paise),
      case p_method when 'CASH' then 'in cash' when 'BANK_TRANSFER' then 'by bank transfer' else 'by UPI' end,
      private.period_label(i.period)),
    jsonb_build_object('receiptId', v_receipt), true);
  return jsonb_build_object('paymentId', v_payment, 'receiptId', v_receipt);
end $$;

-- Collections ledger: every confirmed payment, payer and beneficiaries kept apart. Dates are India dates.
create function public.owner_ledger(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_owner uuid := private.owner_id();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'paymentId', pm.id, 'confirmedAt', pm.confirmed_at, 'method', pm.method, 'amountReceivedPaise', pm.amount_received,
      'utr', pm.utr, 'note', pm.note, 'orderReference', o.reference,
      'payerName', coalesce(pu.full_name, (select u.full_name from public.receipts rc join public.tenants t on t.id = rc.beneficiary_tenant_id
                                           join public.profiles u on u.id = t.user_id where rc.payment_id = pm.id limit 1)),
      'beneficiaries', coalesce((
        select jsonb_agg(jsonb_build_object('receiptId', rc.id, 'receiptNo', rc.receipt_no, 'tenantId', rc.beneficiary_tenant_id,
                 'tenantName', u.full_name, 'room', r.room_number, 'period', i.period, 'amountPaise', rc.amount) order by i.period)
        from public.receipts rc join public.invoices i on i.id = rc.invoice_id join public.tenants t on t.id = rc.beneficiary_tenant_id
        join public.profiles u on u.id = t.user_id join public.tenancies ty on ty.id = i.tenancy_id
        join public.beds b on b.id = ty.bed_id join public.rooms r on r.id = b.room_id
        where rc.payment_id = pm.id), '[]'::jsonb)
    ) order by pm.confirmed_at desc)
    from (select * from public.payments where owner_id = v_owner
            and (p_from is null or confirmed_at >= (p_from::timestamp at time zone 'Asia/Kolkata'))
            and (p_to is null or confirmed_at < ((p_to + 1)::timestamp at time zone 'Asia/Kolkata'))
          order by confirmed_at desc limit 500) pm
    left join public.payment_orders o on o.id = pm.order_id left join public.profiles pu on pu.id = o.payer_user_id
  ), '[]'::jsonb);
end $$;

-- Releases orders that never got a UTR, so their bills can be paid again. Run by pg_cron.
create function private.expire_stale_orders() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  update public.payment_orders set status = 'EXPIRED' where status = 'CREATED' and expires_at <= now();
  get diagnostics n = row_count;
  return n;
end $$;
