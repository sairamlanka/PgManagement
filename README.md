# PG Manager

A mobile app for PG (paying guest) owners and tenants: one Flutter app with Owner and Tenant roles, backed by a NestJS + PostgreSQL API.

- Owners manage properties, rooms and beds, register tenants (email invite to set a password), and confirm rent payments.
- Tenants see their rent and pay it, or pay for other tenants, by UPI straight to the owner's own UPI ID. No payment gateway and no commission: an invoice is marked paid only when the owner confirms the money arrived.

Design package (architecture, schema, APIs, flows, screens, payments, security): https://claude.ai/artifact/ErwxB48xTTwyC8GLf3PuBt

## Repository layout

```
apps/api/      NestJS API, Prisma schema and migrations, e2e tests
apps/mobile/   Flutter app (Android and iOS)
infra/         docker-compose for local Postgres and Redis
```

## Run the API locally

```bash
docker compose -f infra/docker-compose.yml up -d
cd apps/api
cp .env.example .env    # set JWT_SECRET and FIELD_ENCRYPTION_KEY (openssl rand -base64 32)
npm install
npx prisma migrate deploy
npm run start:dev       # http://localhost:3000/api/v1/health
```

Tests run against a separate database (`pg_manager_test` by default, or `TEST_DATABASE_URL`):

```bash
DATABASE_URL=postgresql://postgres:postgres@localhost:5432/pg_manager_test npx prisma migrate deploy
npm test
```

In development, emails (invites, password resets) are not sent; the API logs that a message was queued.

## Run the app

```bash
cd apps/mobile
flutter pub get
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000/api/v1   # Android emulator
```

Invite and reset emails link to `pgmanager://app/activate?token=...` and `pgmanager://app/reset-password?token=...`, which open the app.

## Milestones

1. Foundation: auth (register owner, login by email or mobile, refresh rotation, logout, forgot and reset password, tenant activation), schema, role-based app shells. **Done**
2. Properties, rooms, beds, owner UPI ID and the bed availability board. **Done**
3. Tenant registration with invite email and Aadhaar image upload, search, move, check-out. **Done**
4. Monthly invoices, owner dashboard, tenant home. **Done**
5. Direct UPI payments: UPI intent and QR, UTR submission, owner confirmation, pay for others, receipts. **Done**
6. Notifications (inbox, push, email, rent reminders) and security hardening (S3 and SES drivers, safe access logs, route security sweep). **Done**
