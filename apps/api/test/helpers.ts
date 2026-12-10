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
