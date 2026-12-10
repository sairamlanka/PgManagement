import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';

const url = Deno.env.get('SUPABASE_URL')!;
// Supabase provides these to every Edge Function. The service key never leaves the server.
const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? Deno.env.get('SUPABASE_PUBLISHABLE_KEY')!;
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_SECRET_KEY')!;

const opts = { auth: { persistSession: false, autoRefreshToken: false } };

/** Acts as the calling user: every database function checks their role and ownership. */
export function userClient(req: Request): SupabaseClient {
  return createClient(url, anonKey, { ...opts, global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } } });
}

/** Signed-out client, for signing in. */
export function anonClient(): SupabaseClient {
  return createClient(url, anonKey, opts);
}

/** Service role. Only used after the user's own rights were checked, or for server-to-server jobs. */
export function adminClient(): SupabaseClient {
  return createClient(url, serviceKey, opts);
}
