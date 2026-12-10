// Owner registers a tenant: checks the bed and contact details, creates the tenant's login (Supabase sends
// the invite email with a link to set a password), then creates the tenant and their stay in one transaction.
import { adminClient, userClient } from '../_shared/supabase.ts';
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
  const { ownerId } = check.data as { ownerId: string; propertyName: string };

  const admin = adminClient();
  const invited = await admin.auth.admin.inviteUserByEmail(email, {
    data: { full_name: b.fullName.trim(), phone: b.phone, role: 'tenant' },
    redirectTo: appRedirect('/activate'),
  });
  if (invited.error || !invited.data.user) {
    console.error('invite failed', invited.error?.status);
    return error('INVITE_FAILED', 'Could not send the invite email. Check the address and try again.', 502);
  }
  const userId = invited.data.user.id;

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
  const detail = await user.rpc('get_tenant', { p_id: created.data });
  return detail.error ? fromDb(detail.error) : json(detail.data, 201);
});
