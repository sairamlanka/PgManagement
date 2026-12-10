// Called by the database (pg_net) for each new notification: push to the user's devices and, for money
// events, an email. Bodies carry amounts, months and short names only; never UTRs, ID data or sign-in links.
import { adminClient } from '../_shared/supabase.ts';
import { error, hasWebhookSecret, json } from '../_shared/http.ts';
import { sendPush } from '../_shared/fcm.ts';
import { sendEmail } from '../_shared/email.ts';

interface Delivery {
  title: string;
  body: string;
  type: string;
  data: Record<string, unknown>;
  sendEmail: boolean;
  email: string;
  active: boolean;
  tokens: string[];
}

Deno.serve(async (req) => {
  if (!hasWebhookSecret(req)) return error('FORBIDDEN', 'Forbidden', 403);
  const { id } = (await req.json().catch(() => ({}))) as { id?: string };
  if (!id) return error('INVALID_INPUT', 'id is required');
  const admin = adminClient();
  const { data, error: e } = await admin.rpc('svc_notification_delivery', { p_id: id });
  if (e || !data) return error('NOT_FOUND', 'Not found', 404);
  const n = data as Delivery;
  if (!n.active) return json({ pushed: 0, emailed: false });

  const dataStrings: Record<string, string> = { type: n.type };
  for (const [k, v] of Object.entries(n.data ?? {})) dataStrings[k] = String(v);
  const invalid = await sendPush(n.tokens, { title: n.title, body: n.body, data: dataStrings }).catch((err) => {
    console.warn('push failed', String(err).slice(0, 100));
    return [] as string[];
  });
  if (invalid.length) await admin.rpc('svc_remove_device_tokens', { p_tokens: invalid });
  const emailed = n.sendEmail ? await sendEmail(n.email, n.title, n.body).catch(() => false) : false;
  return json({ pushed: n.tokens.length - invalid.length, emailed });
});
