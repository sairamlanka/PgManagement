// Owner registers a tenant: checks the bed and contact details, creates the tenant's login, then creates the
// tenant and their stay in one transaction. The invite email (a link to set a password) is sent after the
// reply, so the owner isn't kept waiting on the mail server. The tenant uploads their own Aadhaar later.
import { adminClient, anonClient, userClient } from '../_shared/supabase.ts';
import { sendEmail } from '../_shared/email.ts';

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
const later = (p: Promise<unknown>) => (typeof EdgeRuntime !== 'undefined' ? EdgeRuntime.waitUntil(p) : p);
import { appRedirect, error, fromDb, json } from '../_shared/http.ts';

interface Body {
  fullName: string;
  phone: string;
  email: string;
  bedId: string;
  joiningDate: string;
  monthlyRentPaise?: number;
  idType?: string;
  idLast4?: string;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return error('METHOD_NOT_ALLOWED', 'Use POST', 405);
  const b = (await req.json().catch(() => null)) as Body | null;
  if (!b || !b.fullName?.trim() || !b.email?.includes('@') || !b.bedId || !/^\d{4}-\d{2}-\d{2}$/.test(b.joiningDate ?? '')) {
    return error('INVALID_INPUT', 'Name, email, mobile number, bed and joining date are required');
  }
  if (b.idLast4 && !/^\d{4}$/.test(b.idLast4)) return error('INVALID_ID', 'Enter only the last 4 digits');
  const email = b.email.trim().toLowerCase();

  const user = userClient(req);
  const check = await user.rpc('check_new_tenant', { p_bed_id: b.bedId, p_email: email, p_phone: b.phone });
  if (check.error) return fromDb(check.error);
  const { ownerId, propertyName } = check.data as { ownerId: string; propertyName: string };

  const admin = adminClient();
  // Creates the login without sending anything yet.
  const invited = await admin.auth.admin.generateLink({
    type: 'invite',
    email,
    options: { data: { full_name: b.fullName.trim(), phone: b.phone, role: 'tenant' }, redirectTo: appRedirect('/activate') },
  });
  if (invited.error || !invited.data.user) {
    console.error('invite failed', invited.error?.status);
    return error('INVITE_FAILED', 'Could not create the tenant login. Check the email address and try again.', 502);
  }
  const userId = invited.data.user.id;
  const link = invited.data.properties.action_link;

  const created = await admin.rpc('svc_create_tenant', {
    p_owner_id: ownerId,
    p_user_id: userId,
    p_bed_id: b.bedId,
    p_joining_date: b.joiningDate,
    p_monthly_rent_paise: b.monthlyRentPaise ?? null,
    p_id_type: b.idType ?? null,
    p_id_last4: b.idLast4 ?? null,
  });
  if (created.error) {
    // Undo the login so the owner can try again.
    await admin.auth.admin.deleteUser(userId);
    return fromDb(created.error);
  }
  later(sendInvite(email, b.fullName.trim(), propertyName ?? 'your PG', link));
  const detail = await user.rpc('get_tenant', { p_id: created.data });
  return detail.error ? fromDb(detail.error) : json(detail.data, 201);
});

/** Brevo when it is set up (branded email with the invite link); otherwise Supabase's own email. */
async function sendInvite(email: string, name: string, propertyName: string, link: string) {
  const sent = await sendEmail(
    email,
    `You're invited to ${propertyName} on PG Manager`,
    `Hi ${name.split(' ')[0]},\n\nYour PG owner added you to ${propertyName}. Open this link on your phone to set your password ` +
      `and start using the app (it works for 24 hours):\n\n${link}`,
  ).catch(() => false);
  if (sent) return;
  const r = await anonClient().auth.resetPasswordForEmail(email, { redirectTo: appRedirect('/activate') });
  if (r.error) console.warn('invite email failed', r.error.status);
}
