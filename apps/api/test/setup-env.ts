process.env.NODE_ENV = 'test';
process.env.DATABASE_URL = process.env.TEST_DATABASE_URL ?? 'postgresql://postgres@localhost:5432/pg_manager_test';
process.env.JWT_SECRET = 'test-secret-test-secret-test-secret-123456';
process.env.FIELD_ENCRYPTION_KEY = Buffer.alloc(32, 7).toString('base64');
process.env.APP_LINK_BASE = 'pgmanager://app';
process.env.MAIL_TRANSPORT = 'memory';
process.env.THROTTLE_DISABLED = 'true';
process.env.STORAGE_DIR = '/tmp/pg-manager-test-storage';
