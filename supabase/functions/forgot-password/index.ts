// Password reset by email or mobile number. Always answers the same way, so it can't be used to find out
// whether an account exists. Supabase Auth sends the email (with its own rate limits).
import { adminClient, anonClient } from '../_shared/supabase.ts';
import { appRedirect, error } from '../_shared/http.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return error('METHOD_NOT_ALLOWED', 'Use POST', 405);
  const { identifier } = (await req.json().catch(() => ({}))) as { identifier?: string };
  const id = (identifier ?? '').trim();
  if (!id) return error('INVALID_INPUT', 'Enter your email or mobile number');
  let email: string | null = id.includes('@') ? id.toLowerCase() : null;
  if (!email) {
    const { data } = await adminClient().rpc('svc_email_for_phone', { p_phone: id });
    email = (data as string | null) ?? null;
  }
  if (email) await anonClient().auth.resetPasswordForEmail(email, { redirectTo: appRedirect('/reset-password') });
  return new Response(JSON.stringify({ sent: true }), { status: 202, headers: { 'Content-Type': 'application/json' } });
});
