// Sends a tenant who hasn't activated yet a fresh link to set their password.
import { anonClient, userClient } from '../_shared/supabase.ts';
import { appRedirect, error, fromDb } from '../_shared/http.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return error('METHOD_NOT_ALLOWED', 'Use POST', 405);
  const { tenantId } = (await req.json().catch(() => ({}))) as { tenantId?: string };
  if (!tenantId) return error('INVALID_INPUT', 'tenantId is required');
  const target = await userClient(req).rpc('tenant_invite_target', { p_id: tenantId });
  if (target.error) return fromDb(target.error);
  const { email } = target.data as { email: string };
  const sent = await anonClient().auth.resetPasswordForEmail(email, { redirectTo: appRedirect('/activate') });
  if (sent.error) return error('INVITE_FAILED', 'Could not send the email. Try again in a minute.', 502);
  return new Response(null, { status: 204 });
});
