# Security and privacy checklist

How each requirement in the product spec is met on Supabase, and where it is tested. Every control is in the database or in an Edge Function; the app only mirrors it for a better experience. Database tests are in `supabase/tests` (`owner`, `payments`, `security`).

## How the backend is locked down

- Row Level Security is on for every table, with no policies, and all table privileges are revoked from `anon` and `authenticated`. The app cannot read or write any table directly with the publishable key.
- The app calls only `public` database functions (`SECURITY DEFINER`, fixed empty `search_path`). Each one checks the caller's role and ownership itself. Internal helpers live in the unexposed `private` schema.
- `svc_*` functions can be called only with the service key, which exists only inside Edge Functions.
- A test sweeps every function: none run for signed-out users, tenants are refused every owner function and owners every tenant function, `svc_*` is refused for app users, and direct table access fails (`security.test.js`).

## Identity documents (Aadhaar)

| Requirement | How | Test |
|---|---|---|
| No Aadhaar document is publicly accessible | Private Storage bucket `id-documents` with no access policies for app users (encrypted at rest by Supabase). The tenant uploads their own ID from their profile; owners can only view or delete. Upload and viewing go only through the `id-document` Edge Function, which checks the caller in the database first and sniffs file type from the bytes. | `owner.test.js`, `security.test.js` |
| Authorised viewing only, by short-lived links | Only the tenant and their own owner get a signed URL, valid for 5 minutes. Each view is audited. | `owner.test.js` |
| No tenant sees another tenant's documents | Tenant functions act only on the caller's own record; other owners get 404. | `security.test.js` |
| Mask Aadhaar in the UI | Only the last 4 digits are stored as text, shown as `XXXX XXXX 1234`. | `owner.test.js` |
| Retention and deletion (DPDP Act 2023) | Consent is recorded when the tenant activates. A daily job (`id-retention`) deletes images 90 days after check-out or deactivation; the owner can delete earlier. | `owner.test.js` |

## Payments

| Requirement | How | Test |
|---|---|---|
| No payment is marked successful without backend verification | No gateway. A UPI redirect or UTR only moves an order to "awaiting confirmation"; a bill becomes Paid only when the owner calls `confirm_payment`. | `payments.test.js` |
| Never store UPI PINs, OTPs or card details | The app hands off with a `upi://pay` link; PINs never touch this system. Only the 12-digit UTR is stored. | by design |
| Idempotent payments | An idempotency key is required to create an order and is re-checked after the locks. Confirming twice is a no-op. A UTR is unique per owner. | `payments.test.js` |
| Transactions and locking | Orders, bills and beds are locked with `SELECT ... FOR UPDATE`; partial unique indexes allow one active stay per bed and per tenant. | `owner.test.js`, `payments.test.js` |
| No tenant sees another tenant's payment history | History is filtered by payer or beneficiary. Paying for someone shows only their short name and amount due. Payee lookups are limited to 20 an hour. | `payments.test.js` |

## Access control

| Requirement | How | Test |
|---|---|---|
| Owners can't see other owners' data | Every owner function scopes by the caller's owner id; a foreign id returns 404, so ids can't be probed. | `owner.test.js`, `payments.test.js` |
| Sensitive operations audited | Invites, ID uploads, views and deletes, payment confirm, reject and record, moves, check-outs and deactivations write to `audit_logs` without sensitive values. | across suites |
| Sessions | Supabase Auth (bcrypt passwords, short-lived JWTs, rotating refresh tokens, built-in rate limits). Sessions are kept in `flutter_secure_storage`. Deactivating a tenant bans the auth user, deletes their sessions and removes push devices. | `owner.test.js` |

## Logs and secrets

| Requirement | How |
|---|---|
| No sensitive data in logs | Edge Functions log only error names and codes, never bodies, tokens, UTRs or files. Database errors return a code and message only. |
| Notifications carry no secrets | Push and email contain amounts, months and short names only; never UTRs, ID data or sign-in links. |
| No secrets in the mobile app | The app holds only the project URL and publishable key, which are public by design and grant nothing on their own (see lockdown above). The service key, webhook secret, FCM and Brevo keys are Edge Function secrets. |
| Webhooks | `deliver-notification` and `id-retention` require `x-webhook-secret`, compared in constant time. |

## Not yet done

- Firebase push in the app needs your Firebase project files (`google-services.json`). The server side and the in-app inbox are ready.
- Owner two-factor sign-in (Supabase TOTP MFA) is planned.
- Release builds should use `--obfuscate --split-debug-info`; Android has `allowBackup=false`.
- An independent penetration test before launch.
