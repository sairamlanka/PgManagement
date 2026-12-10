/** One error shape for the app: { code, message }. Never includes stack traces or internals. */
export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });
}

export function error(code: string, message: string, status = 400): Response {
  return json({ code, message }, status);
}

/** Maps an error from a database function (raised with a code in the hint) to a response. */
export function fromDb(e: { code?: string; message?: string; hint?: string | null } | null): Response {
  const status = e?.code && /^PT\d{3}$/.test(e.code) ? Number(e.code.slice(2)) : 500;
  if (status === 500) {
    console.error('database error', e?.code);
    return error('INTERNAL_ERROR', 'Something went wrong', 500);
  }
  return error(e?.hint ?? 'ERROR', e?.message ?? 'Request failed', status);
}

/** For server-to-server calls (database triggers and cron): a shared secret, compared in constant time. */
export function hasWebhookSecret(req: Request): boolean {
  const expected = Deno.env.get('WEBHOOK_SECRET') ?? '';
  const got = req.headers.get('x-webhook-secret') ?? '';
  if (!expected || expected.length !== got.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ got.charCodeAt(i);
  return diff === 0;
}

export const appRedirect = (path: string) => `${Deno.env.get('APP_LINK_BASE') ?? 'pgmanager://app'}${path}`;
