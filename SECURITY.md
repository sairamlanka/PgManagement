# Security and privacy checklist

How each requirement in the product spec is met, and where it is tested. Every control below is in the API; the app only mirrors it for a better experience.

## Identity documents (Aadhaar)

| Requirement | How | Test |
|---|---|---|
| No Aadhaar document is publicly accessible | Images are encrypted with AES-256-GCM in the API before storage, kept under random 32-character keys on local disk (0600) or a private S3 bucket with SSE-KMS. There is no public URL. | `tenants.e2e`: upload, view link, expiry |
| Authorised viewing only, by short-lived links | Only the tenant's own owner can request a link; it is HMAC-signed and expires in 5 minutes. Issue and every fetch are audited. Served `inline`, `no-store`, with a deny-all CSP. | `tenants.e2e` |
| No tenant sees another tenant's documents | Tenants have no document routes at all; owners are scoped by `ownerId` (other owners get 404). | `tenants.e2e`, `security.e2e` |
| Mask Aadhaar in the UI | Only the last 4 digits are stored as text, shown as `XXXX XXXX 1234`. | `tenants.e2e` |
| Retention and deletion (DPDP Act 2023) | Consent is recorded when the tenant activates. Images are deleted 90 days after check-out or deactivation by a daily job; the owner can delete earlier. | `tenants.e2e` |

## Payments

| Requirement | How | Test |
|---|---|---|
| No payment is marked successful without backend verification | There is no gateway. A UPI redirect or the tenant's UTR only moves an order to "awaiting confirmation"; an invoice becomes Paid only when the owner confirms receipt in the API. | `payments.e2e` |
| Never store UPI PINs, OTPs or card details | The app hands off to the tenant's UPI app with a `upi://pay` link; PINs never touch this system. Only the UTR (bank reference) is stored. | by design |
| Idempotent payments | `Idempotency-Key` is required on order creation and re-checked inside the transaction. Confirming twice is a no-op. UTR is unique per owner. | `payments.e2e` (concurrent same key) |
| Transactions and locking | Orders, invoices and beds are locked with `SELECT ... FOR UPDATE`; bed allocation uses partial unique indexes (one active stay per bed and per tenant). | `tenants.e2e`, `payments.e2e` |
| No tenant sees another tenant's payment history | History is filtered by payer or beneficiary. Paying for someone shows only their short name and amount due. | `payments.e2e` |

## Access control

| Requirement | How | Test |
|---|---|---|
| Owners can't see other owners' data | Every owner query is scoped by `ownerId`; a foreign id returns 404, not 403, so ids can't be probed. | `properties.e2e`, `tenants.e2e`, `invoices.e2e`, `payments.e2e` |
| Every route needs sign-in and the right role | A global JWT guard (opt-out with `@Public()`) and a roles guard. A test walks every registered route: anything not on the public list must return 401 signed out, and every owner or tenant route must refuse the other role. | `security.e2e` |
| Sensitive operations audited | Logins, invites, ID uploads and views, payment confirm, reject and record, receipts, moves and check-outs write to `audit_logs`, with sensitive fields redacted. | across suites |
| Sessions | Argon2id passwords; 15-minute access tokens; refresh tokens hashed, rotated, with reuse detection that revokes the family; lockout after 5 failed logins. Deactivating a tenant revokes sessions and removes push devices. | `auth.e2e`, `notifications.e2e` |

## Logs and secrets

| Requirement | How | Test |
|---|---|---|
| No sensitive data in logs | The access log writes only method, route pattern (e.g. `/files/:token`), status, time, request id and a short user id prefix; never the real path, query, headers or body. Errors log name and message only. Audit metadata passes through `redact()`. | `notifications.e2e` (access log), `security.e2e` |
| Notifications carry no secrets | Push and email bodies contain amounts, months and short names only; never UTRs, ID data or sign-in links. | `notifications.e2e` |
| No secrets in the mobile app | The app holds only the API base URL. JWT, encryption and FCM keys live on the server (secrets manager in production). Tokens on the device are in `flutter_secure_storage`. | by design |
| Errors don't leak internals | One error shape `{code, message, requestId}`; no stack traces. | `security.e2e` |

## Production setup

- `STORAGE_DRIVER=s3` with Block Public Access on, SSE-KMS, and a bucket policy denying non-TLS access.
- `MAIL_TRANSPORT=ses` and `PUSH_DRIVER=fcm`, with credentials from the task role and secrets manager.
- Run more than one API instance only after moving rate limits to Redis (the in-memory limiter is per instance). Scheduled jobs are idempotent, so a second instance is safe.
- Android: `allowBackup=false`. Release builds should enable obfuscation (`--obfuscate --split-debug-info`).

## Not yet done

- Firebase push in the app needs your Firebase project files (`google-services.json`, `GoogleService-Info.plist`). The API side, device registration and the in-app inbox are ready.
- Owner two-factor sign-in (TOTP) is planned; the `mfa_secret_enc` column is in place.
- An independent penetration test before launch.
