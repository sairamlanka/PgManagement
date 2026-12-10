import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { configureApp } from '../src/bootstrap';
import { MailService } from '../src/mail/mail.service';
import { PrismaService } from '../src/prisma/prisma.service';

export async function createTestApp() {
  const moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
  const app = configureApp(moduleRef.createNestApplication());
  await app.init();
  return {
    app,
    prisma: app.get(PrismaService),
    mail: app.get(MailService),
    http: () => request(app.getHttpServer()),
  };
}

export async function resetDb(prisma: PrismaService) {
  const tables = await prisma.$queryRaw<{ tablename: string }[]>`
    SELECT tablename FROM pg_tables WHERE schemaname = 'public' AND tablename <> '_prisma_migrations'`;
  await prisma.$executeRawUnsafe(`TRUNCATE ${tables.map((t) => `"${t.tablename}"`).join(', ')} RESTART IDENTITY CASCADE`);
}

export function tokenFromLink(link: string | undefined): string {
  const m = /token=([^&\s]+)/.exec(link ?? '');
  if (!m) throw new Error('no token in link');
  return m[1];
}

export const OWNER = {
  fullName: 'Asha Rao',
  email: 'asha@example.com',
  phone: '9876543210',
  password: 'Str0ngPassw0rd',
  businessName: 'Asha PG',
};

export async function registerOwner(app: INestApplication, overrides: Partial<typeof OWNER> = {}) {
  const res = await request(app.getHttpServer()).post('/api/v1/auth/register-owner').send({ ...OWNER, ...overrides }).expect(201);
  return res.body as { accessToken: string; refreshToken: string; role: string };
}

export type TestApp = Awaited<ReturnType<typeof createTestApp>>;

export const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

/** Creates an ACTIVE tenant user directly (tenant registration arrives in milestone 3) and logs in. */
export async function createTenantLogin(t: TestApp, ownerId: string, email = 'tenant@example.com', phone = '9123456780') {
  const { AuthService } = await import('../src/auth/auth.service');
  const hash = await t.app.get(AuthService).hashPassword('Tenant12345');
  const user = await t.prisma.user.create({
    data: {
      email, phone: `+91${phone}`, fullName: 'Ravi Kumar', passwordHash: hash, role: 'TENANT', status: 'ACTIVE',
      tenant: { create: { ownerId, tenantCode: `T${phone.slice(-6)}` } },
    },
    include: { tenant: true },
  });
  const res = await t.http().post('/api/v1/auth/login').send({ identifier: email, password: 'Tenant12345' }).expect(200);
  return { user, tenant: user.tenant!, accessToken: res.body.accessToken as string };
}
