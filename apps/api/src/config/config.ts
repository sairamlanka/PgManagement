export interface AppConfig {
  nodeEnv: string;
  port: number;
  jwtSecret: string;
  accessTokenTtlSec: number;
  refreshTokenTtlDays: number;
  fieldEncryptionKey: Buffer;
  appLinkBase: string;
  mailTransport: 'console' | 'memory' | 'ses';
  mailFrom: string;
  /** Where encrypted private documents are stored (local driver). */
  storageDir: string;
  /** Public base URL of this API, used to build signed file links. */
  publicUrl: string;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const jwtSecret = env.JWT_SECRET ?? '';
  if (jwtSecret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');
  const key = Buffer.from(env.FIELD_ENCRYPTION_KEY ?? '', 'base64');
  if (key.length !== 32) throw new Error('FIELD_ENCRYPTION_KEY must be 32 bytes, base64-encoded');
  return {
    nodeEnv: env.NODE_ENV ?? 'development',
    port: Number(env.PORT ?? 3000),
    jwtSecret,
    accessTokenTtlSec: 15 * 60,
    refreshTokenTtlDays: 30,
    fieldEncryptionKey: key,
    appLinkBase: env.APP_LINK_BASE ?? 'pgmanager://app',
    mailTransport: (env.MAIL_TRANSPORT as AppConfig['mailTransport']) ?? 'console',
    mailFrom: env.MAIL_FROM ?? 'PG Manager <no-reply@example.com>',
    storageDir: env.STORAGE_DIR ?? './.private-storage',
    publicUrl: (env.APP_PUBLIC_URL ?? 'http://localhost:3000').replace(/\/$/, ''),
  };
}

export const APP_CONFIG = Symbol('APP_CONFIG');
