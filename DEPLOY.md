# Deploying to Supabase (free plan)

Everything runs on one Supabase project: Auth, Postgres, Storage, Edge Functions and scheduled jobs. The project is `zslkfgzaxtafmmothnbn` (region Mumbai). The only other free services are Brevo (email) and Firebase Cloud Messaging (push).

## 1. Database and functions

With the [Supabase CLI](https://supabase.com/docs/guides/cli) on your PC, from the repo root:

```bash
supabase login
supabase link --project-ref zslkfgzaxtafmmothnbn      # asks for the database password
supabase db push --remote                              # applies supabase/migrations (CLI v3 defaults to a local stack)
supabase functions deploy --project-ref zslkfgzaxtafmmothnbn   # deploys all functions in supabase/functions
```

`supabase/config.toml` already turns off JWT checks for `deliver-notification`, `id-retention` (they use the webhook secret instead), `phone-login` and `forgot-password` (called before sign-in).

Before `db push`, enable the **pg_cron** and **pg_net** extensions in Dashboard > Database > Extensions. The migration creates the scheduled jobs only when pg_cron is on. If you enable it later, re-run the last block of `20261211000500_notifications_jobs.sql` in the SQL editor.

## 2. Secrets for the Edge Functions

Dashboard > Edge Functions > Secrets, or:

```bash
supabase secrets set WEBHOOK_SECRET=<long random string, e.g. openssl rand -hex 32>
supabase secrets set APP_LINK_BASE=pgmanager://app
supabase secrets set BREVO_API_KEY=<from brevo.com > SMTP & API>
supabase secrets set MAIL_FROM_EMAIL=<a sender verified in Brevo> MAIL_FROM_NAME="PG Manager"
supabase secrets set FCM_SERVICE_ACCOUNT="$(cat firebase-service-account.json)"
```

`SUPABASE_URL` and the service key are provided by Supabase automatically. Without Brevo or FCM the app still works; those notifications just stay in the in-app inbox.

## 3. Let the database call the functions

In the SQL editor (use the same secret as `WEBHOOK_SECRET`):

```sql
insert into private.settings(key, value) values
  ('functions_url', 'https://zslkfgzaxtafmmothnbn.supabase.co/functions/v1'),
  ('webhook_secret', '<same value as WEBHOOK_SECRET>')
on conflict (key) do update set value = excluded.value;
```

Until this is set, notifications are stored in the inbox but not pushed or emailed, and the 90-day ID deletion job does nothing.

## 4. Auth settings (Dashboard > Authentication)

- **URL configuration:** Site URL `pgmanager://app`; add redirect URL `pgmanager://app/**`.
- **Email (SMTP):** Supabase's built-in mail only sends a few emails an hour. Set custom SMTP to Brevo: host `smtp-relay.brevo.com`, port 587, your Brevo SMTP login and key. Brevo's free plan allows 300 emails a day.
- **Confirm email:** on is safer (owners confirm before first sign-in). Tenants are invited and confirm through the invite link either way.
- **Phone provider:** leave off. Phone sign-in uses the phone number with a password, so no paid SMS is needed.

## 5. Build the app

The project URL and publishable key are already the defaults in `apps/mobile/lib/core/config.dart`, so a release APK talks to Supabase from any network:

```bash
cd apps/mobile
flutter build apk --release
```

The APK is at `build/app/outputs/flutter-apk/app-release.apk`. For a different project, add `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...`.

## Free plan limits to know

- A free project **pauses after 7 days without activity**. Open the dashboard and restore it if that happens; data is kept.
- 500 MB database, 1 GB storage (ID images are compressed to about 200 KB each), 500k Edge Function calls a month, 2 free projects per account.
- Never put the secret/service key or database password in the app or in chat.
