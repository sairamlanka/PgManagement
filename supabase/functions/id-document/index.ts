// Tenant ID images (Aadhaar etc.) in the private "id-documents" bucket. App users have no storage access at
// all; this function checks the owner through the database first, then works with the service role.
//   POST   ?tenantId=&side= + multipart file  upload or replace one side (JPG, PNG or PDF, 5 MB max)
//   GET    ?tenantId=&side=                  a signed link that works for 5 minutes (audited)
//   DELETE ?tenantId=&side=                  delete one side now
import { adminClient, userClient } from '../_shared/supabase.ts';
import { error, fromDb, json } from '../_shared/http.ts';

const BUCKET = 'id-documents';
const MAX_BYTES = 5 * 1024 * 1024;

/** Trust the file's first bytes, not its name or the client's content type. */
function sniff(b: Uint8Array): { mime: string; ext: string } | null {
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { mime: 'image/jpeg', ext: 'jpg' };
  if (b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return { mime: 'image/png', ext: 'png' };
  if (b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46) return { mime: 'application/pdf', ext: 'pdf' };
  return null;
}

Deno.serve(async (req) => {
  const user = userClient(req);
  const admin = adminClient();

  if (req.method === 'POST') {
    const form = await req.formData().catch(() => null);
    const q = new URL(req.url).searchParams;
    const tenantId = q.get('tenantId') ?? form?.get('tenantId')?.toString();
    const side = q.get('side') ?? form?.get('side')?.toString() ?? '';
    const file = form?.get('file');
    if (!tenantId || !['front', 'back'].includes(side)) return error('INVALID_INPUT', 'tenantId and side (front or back) are required');
    if (!(file instanceof File)) return error('FILE_REQUIRED', 'Choose a photo or PDF to upload');
    if (file.size > MAX_BYTES) return error('FILE_TOO_LARGE', 'File must be 5 MB or smaller');
    const target = await user.rpc('id_document_upload_target', { p_tenant_id: tenantId, p_side: side });
    if (target.error) return fromDb(target.error);
    const bytes = new Uint8Array(await file.arrayBuffer());
    const kind = sniff(bytes);
    if (!kind) return error('FILE_TYPE', 'Only JPG, PNG or PDF files are allowed');

    const folder = (target.data as { folder: string }).folder;
    const ownerId = folder.split('/')[0];
    const path = `${folder}/${side}-${crypto.randomUUID()}.${kind.ext}`;
    const up = await admin.storage.from(BUCKET).upload(path, bytes, { contentType: kind.mime, upsert: false });
    if (up.error) return error('UPLOAD_FAILED', 'Upload failed. Try again.', 502);
    const set = await admin.rpc('svc_set_id_document', { p_owner_id: ownerId, p_tenant_id: tenantId, p_side: side, p_path: path });
    if (set.error) {
      await admin.storage.from(BUCKET).remove([path]);
      return fromDb(set.error);
    }
    if (set.data) await admin.storage.from(BUCKET).remove([set.data as string]);
    return json({ side, uploaded: true }, 201);
  }

  const q = new URL(req.url).searchParams;
  const tenantId = q.get('tenantId');
  const side = q.get('side') ?? '';
  if (!tenantId || !['front', 'back'].includes(side)) return error('INVALID_INPUT', 'tenantId and side are required');

  if (req.method === 'GET') {
    const path = await user.rpc('id_document_view_path', { p_tenant_id: tenantId, p_side: side });
    if (path.error) return fromDb(path.error);
    const signed = await admin.storage.from(BUCKET).createSignedUrl(path.data as string, 300);
    if (signed.error) return error('NOT_FOUND', 'Not found', 404);
    return json({ url: signed.data.signedUrl, expiresAt: new Date(Date.now() + 300_000).toISOString() });
  }

  if (req.method === 'DELETE') {
    const path = await user.rpc('delete_id_document', { p_tenant_id: tenantId, p_side: side });
    if (path.error) return fromDb(path.error);
    await admin.storage.from(BUCKET).remove([path.data as string]);
    return new Response(null, { status: 204 });
  }

  return error('METHOD_NOT_ALLOWED', 'Use GET, POST or DELETE', 405);
});
