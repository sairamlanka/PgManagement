// Sign in with mobile number and password. Looks up the account's email on the server, so emails are never
// revealed, then signs in with Supabase Auth. The same message for every failure, so it can't be used to test
// which numbers are registered.
import { adminClient, anonClient } from '../_shared/supabase.ts';
import { error, json } from '../_shared/http.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return error('METHOD_NOT_ALLOWED', 'Use POST', 405);
  const { phone, password } = (await req.json().catch(() => ({}))) as { phone?: string; password?: string };
  const fail = () => error('INVALID_CREDENTIALS', 'Mobile number or password is incorrect', 401);
  if (!phone || !password) return fail();
  const { data: email } = await adminClient().rpc('svc_email_for_phone', { p_phone: phone });
  if (!email) return fail();
  const { data, error: e } = await anonClient().auth.signInWithPassword({ email: email as string, password });
  if (e || !data.session) return e?.status === 429 ? error('TOO_MANY_ATTEMPTS', 'Too many attempts. Try again later.', 429) : fail();
  return json({ accessToken: data.session.access_token, refreshToken: data.session.refresh_token });
});
