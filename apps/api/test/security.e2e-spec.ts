import { auth, createTenantLogin, createTestApp, registerOwner, resetDb, TestApp } from './helpers';

/**
 * Sweeps every registered route, so a new endpoint can't ship without authentication or with the wrong role.
 * Public routes are listed here on purpose: adding one means updating this list in review.
 */
const PUBLIC = new Set([
  'POST /api/v1/auth/register-owner',
  'POST /api/v1/auth/login',
  'POST /api/v1/auth/refresh',
  'POST /api/v1/auth/forgot-password',
  'POST /api/v1/auth/reset-password',
  'POST /api/v1/auth/activate',
  'GET /api/v1/auth/invite',
  'POST /api/v1/auth/verify-email',
  'GET /api/v1/files/:token',
  'GET /api/v1/health',
]);

const UUID = '6f1c2d3e-4b5a-4c6d-8e7f-9a0b1c2d3e4f';

describe('Route security sweep (e2e)', () => {
  let t: TestApp;
  let routes: { method: string; path: string }[];

  beforeAll(async () => {
    t = await createTestApp();
    const router = t.app.getHttpAdapter().getInstance()._router;
    routes = router.stack
      .filter((l: { route?: unknown }) => l.route)
      .flatMap((l: { route: { path: string; methods: Record<string, boolean> } }) =>
        Object.keys(l.route.methods).map((m) => ({ method: m.toUpperCase(), path: l.route.path })),
      );
  });
  afterAll(async () => {
    await t.app.close();
  });

  const call = (method: string, path: string) => {
    const url = path.replace(/:[A-Za-z]+/g, UUID);
    const req = t.http()[method.toLowerCase() as 'get'](url);
    return req;
  };

  it('finds the routes', () => {
    expect(routes.length).toBeGreaterThan(40);
  });

  it('every non-public route needs a signed-in user', async () => {
    const open: string[] = [];
    for (const r of routes) {
      const key = `${r.method} ${r.path}`;
      if (PUBLIC.has(key)) continue;
      const res = await call(r.method, r.path).send({});
      if (res.status !== 401) open.push(`${key} -> ${res.status}`);
    }
    expect(open).toEqual([]);
  });

  it('tenants are refused on every owner route, and owners on every tenant route', async () => {
    await resetDb(t.prisma);
    const owner = (await registerOwner(t.app)).accessToken;
    const ownerId = (await t.prisma.user.findFirstOrThrow({ where: { role: 'OWNER' } })).id;
    const tenant = (await createTenantLogin(t, ownerId)).accessToken;
    const wrong: string[] = [];
    for (const r of routes) {
      const key = `${r.method} ${r.path}`;
      if (r.path.startsWith('/api/v1/owner/')) {
        const res = await call(r.method, r.path).set(auth(tenant)).send({});
        if (res.status !== 403) wrong.push(`tenant ${key} -> ${res.status}`);
      }
      if (r.path.startsWith('/api/v1/tenant/')) {
        const res = await call(r.method, r.path).set(auth(owner)).send({});
        if (res.status !== 403) wrong.push(`owner ${key} -> ${res.status}`);
      }
    }
    expect(wrong).toEqual([]);
  });

  it('error responses carry no stack traces or internals, and echo a request id', async () => {
    const res = await t.http().get('/api/v1/owner/properties/not-a-uuid').set('X-Request-Id', 'req-12345678').expect(401);
    expect(Object.keys(res.body).sort()).toEqual(['code', 'message', 'requestId']);
    expect(res.body.requestId).toBe('req-12345678');
    expect(res.headers['x-request-id']).toBe('req-12345678');
    expect(res.headers['x-powered-by']).toBeUndefined();
    // A request id that could forge log fields is replaced.
    const bad = await t.http().get('/api/v1/owner/properties').set('X-Request-Id', 'evil rid=admin user=x').expect(401);
    expect(bad.body.requestId).toMatch(/^[0-9a-f-]{36}$/);
  });
});
