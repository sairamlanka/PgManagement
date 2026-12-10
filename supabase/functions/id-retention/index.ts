// Daily (pg_cron): deletes ID images 90 days after check-out or deactivation.
import { adminClient } from '../_shared/supabase.ts';
import { error, hasWebhookSecret, json } from '../_shared/http.ts';

Deno.serve(async (req) => {
  if (!hasWebhookSecret(req)) return error('FORBIDDEN', 'Forbidden', 403);
  const admin = adminClient();
  const { data, error: e } = await admin.rpc('svc_expired_id_documents');
  if (e) return error('INTERNAL_ERROR', 'Could not list documents', 500);
  let purged = 0;
  for (const t of (data ?? []) as { tenantId: string; paths: string[] }[]) {
    const rm = await admin.storage.from('id-documents').remove(t.paths);
    if (rm.error) continue; // try again tomorrow
    await admin.rpc('svc_clear_id_documents', { p_tenant_id: t.tenantId });
    purged++;
  }
  return json({ purged });
});
