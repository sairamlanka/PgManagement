import { createTestApp, OWNER, registerOwner, resetDb, TestApp, tokenFromLink } from './helpers';

describe('Auth (e2e)', () => {
  let t: TestApp;

  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(async () => {
    await t.app.close();
  });
  beforeEach(async () => {
    await resetDb(t.prisma);
    t.mail.outbox.length = 0;
  });

  it('registers an owner, normalises phone, and returns tokens with role', async () => {
    const tokens = await registerOwner(t.app);
    expect(tokens.role).toBe('OWNER');
    const me = await t.http().get('/api/v1/me').set('Authorization', `Bearer ${tokens.accessToken}`).expect(200);
    expect(me.body).toMatchObject({ email: OWNER.email, phone: '+919876543210', role: 'OWNER', businessName: 'Asha PG' });
    expect(me.body.passwordHash).toBeUndefined();
    expect(t.mail.outbox.map((m) => m.template)).toEqual(['verify-email']);
  });

  it('rejects weak passwords, bad phones and unknown fields', async () => {
    await t.http().post('/api/v1/auth/register-owner').send({ ...OWNER, password: 'short' }).expect(400);
    await t.http().post('/api/v1/auth/register-owner').send({ ...OWNER, phone: '12345' }).expect(400);
    await t.http().post('/api/v1/auth/register-owner').send({ ...OWNER, role: 'TENANT' }).expect(400);
  });

  it('rejects duplicate email with a 409 and no internals', async () => {
    await registerOwner(t.app);
    const res = await t.http().post('/api/v1/auth/register-owner').send({ ...OWNER, phone: '9876500000' }).expect(409);
    expect(res.body).toMatchObject({ code: 'CONFLICT' });
    expect(JSON.stringify(res.body)).not.toMatch(/prisma|stack/i);
  });

  it('logs in by email or mobile number', async () => {
    await registerOwner(t.app);
    await t.http().post('/api/v1/auth/login').send({ identifier: 'ASHA@example.com', password: OWNER.password }).expect(200);
    const res = await t.http().post('/api/v1/auth/login').send({ identifier: '+91 98765 43210', password: OWNER.password }).expect(200);
    expect(res.body.role).toBe('OWNER');
  });

  it('gives the same error for unknown user and wrong password', async () => {
    await registerOwner(t.app);
    const a = await t.http().post('/api/v1/auth/login').send({ identifier: 'nobody@example.com', password: 'x' }).expect(401);
    const b = await t.http().post('/api/v1/auth/login').send({ identifier: OWNER.email, password: 'wrong' }).expect(401);
    expect(a.body.code).toBe(b.body.code);
    expect(a.body.message).toBe(b.body.message);
  });

  it('locks the account after 5 failed attempts', async () => {
    await registerOwner(t.app);
    for (let i = 0; i < 5; i++) {
      await t.http().post('/api/v1/auth/login').send({ identifier: OWNER.email, password: 'wrong' }).expect(401);
    }
    const res = await t.http().post('/api/v1/auth/login').send({ identifier: OWNER.email, password: OWNER.password }).expect(403);
    expect(res.body.code).toBe('ACCOUNT_LOCKED');
    const audits = await t.prisma.auditLog.count({ where: { action: 'auth.login_failed' } });
    expect(audits).toBe(5);
  });

  it('rotates refresh tokens and revokes the family on reuse', async () => {
    const first = await registerOwner(t.app);
    const second = await t.http().post('/api/v1/auth/refresh').send({ refreshToken: first.refreshToken }).expect(200);
    expect(second.body.refreshToken).not.toBe(first.refreshToken);
    // Reusing the old token is treated as theft: the new one stops working too.
    await t.http().post('/api/v1/auth/refresh').send({ refreshToken: first.refreshToken }).expect(401);
    await t.http().post('/api/v1/auth/refresh').send({ refreshToken: second.body.refreshToken }).expect(401);
  });

  it('logout revokes the refresh token', async () => {
    const tokens = await registerOwner(t.app);
    await t.http().post('/api/v1/auth/logout').set('Authorization', `Bearer ${tokens.accessToken}`).expect(204);
    await t.http().post('/api/v1/auth/refresh').send({ refreshToken: tokens.refreshToken }).expect(401);
  });

  it('resets a password with a single-use token and signs out all sessions', async () => {
    const tokens = await registerOwner(t.app);
    const forgot = await t.http().post('/api/v1/auth/forgot-password').send({ identifier: OWNER.email }).expect(202);
    // Unknown accounts get the same response.
    const unknown = await t.http().post('/api/v1/auth/forgot-password').send({ identifier: 'x@example.com' }).expect(202);
    expect(unknown.body).toEqual(forgot.body);

    const mail = t.mail.outbox.find((m) => m.template === 'password-reset');
    const token = tokenFromLink(mail?.link);
    await t.http().post('/api/v1/auth/reset-password').send({ token, password: 'NewPassw0rd99' }).expect(204);
    await t.http().post('/api/v1/auth/reset-password').send({ token, password: 'OtherPassw0rd9' }).expect(400);
    await t.http().post('/api/v1/auth/refresh').send({ refreshToken: tokens.refreshToken }).expect(401);
    await t.http().post('/api/v1/auth/login').send({ identifier: OWNER.email, password: 'NewPassw0rd99' }).expect(200);
    const tokenRow = await t.prisma.authToken.findFirst({ where: { purpose: 'RESET' } });
    expect(tokenRow?.tokenHash).not.toBe(token);
  });

  it('requires auth on protected routes and rejects refresh tokens as access tokens', async () => {
    const tokens = await registerOwner(t.app);
    await t.http().get('/api/v1/me').expect(401);
    await t.http().get('/api/v1/me').set('Authorization', `Bearer ${tokens.refreshToken}`).expect(401);
    await t.http().get('/api/v1/health').expect(200);
  });

  it('never writes passwords or tokens into audit metadata', async () => {
    await registerOwner(t.app);
    await t.http().post('/api/v1/auth/login').send({ identifier: OWNER.email, password: 'wrong' });
    const logs = await t.prisma.auditLog.findMany();
    expect(JSON.stringify(logs, (_, v) => (typeof v === 'bigint' ? Number(v) : v))).not.toContain(OWNER.password);
  });
});
