# PG Manager

A mobile app for PG (paying guest) owners and tenants: one Flutter app with Owner and Tenant roles, running entirely on Supabase (free plan).

- Owners manage properties, rooms and beds, register tenants (email invite to set a password), and confirm rent payments.
- Tenants see their rent and pay it, or pay for other tenants, by UPI straight to the owner's own UPI ID. No payment gateway and no commission: a bill is marked paid only when the owner confirms the money arrived.

Design package (architecture, flows, screens, payments, security): https://claude.ai/artifact/ErwxB48xTTwyC8GLf3PuBt

## How it is built

| Part | Where |
|---|---|
| App (Android and iOS) | `apps/mobile`: Flutter, Riverpod, go_router, supabase_flutter |
| Logins, invites, password reset | Supabase Auth |
| Data and all business rules | Supabase Postgres: `supabase/migrations`. Tables are closed to the app; it calls database functions that check who is calling and what they own. |
| Aadhaar and ID images | Private Supabase Storage bucket, only through the `id-document` Edge Function (5-minute links, audited) |
| Invites, ID uploads, push and email, phone sign-in | Supabase Edge Functions: `supabase/functions` |
| Monthly rent, reminders, clean-up | pg_cron inside the database |
| Push notifications | Firebase Cloud Messaging (free) |
| Emails | Supabase Auth emails and notification emails through Brevo's free plan (300 a day) |

## Deploy

See [DEPLOY.md](DEPLOY.md). Short version: apply `supabase/migrations`, deploy `supabase/functions`, set the secrets, then build the app.

## Build the app

```bash
cd apps/mobile
flutter pub get
flutter build apk --release     # build/app/outputs/flutter-apk/app-release.apk
```

The Supabase URL and publishable key are built in (`lib/core/config.dart`), so the APK works on any network. The publishable key is meant to be public: every table is locked and each function checks the caller.

## Tests

```bash
cd supabase/tests && npm install && npm test        # database: every function and security rule, on PostgreSQL 16
cd supabase/functions && deno check */index.ts      # Edge Functions type check
cd apps/mobile && flutter analyze && flutter test   # app
```

The database tests run the real migrations on plain PostgreSQL with a small stand-in for Supabase's auth schema (`supabase/tests/supabase-stub.sql`).

## Milestones

1. Foundation: auth, schema, role-based app shells. **Done**
2. Properties, rooms, beds, owner UPI ID and the bed availability board. **Done**
3. Tenant registration with invite email and Aadhaar image upload, search, move, check-out. **Done**
4. Monthly invoices, owner dashboard, tenant home. **Done**
5. Direct UPI payments: UPI intent and QR, UTR submission, owner confirmation, pay for others, receipts. **Done**
6. Notifications (inbox, push, email, rent reminders) and security hardening. **Done**
7. Moved to Supabase (free plan): Auth, Postgres functions with locked tables, Storage, Edge Functions, pg_cron. **Done**
