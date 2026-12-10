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
  /** Where encrypted private documents are stored. */
  storage: { driver: 'local' | 's3'; dir: string; bucket?: string; region?: string; kmsKeyId?: string };
  /** Push notifications. "fcm" needs a Firebase service account (JSON, base64) from the secrets manager. */
  push: { driver: 'none' | 'memory' | 'fcm'; fcmServiceAccount?: string };
  awsRegion: string;
  /** Public base URL of this API, used to build signed file links. */
  publicUrl: string;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const jwtSecret = env.JWT_SECRET ?? '';
  if (jwtSecret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');
  const key = Buffer.from(env.FIELD_ENCRYPTION_KEY ?? '', 'base64');
  if (key.length !== 32) throw new Error('FIELD_ENCRYPTION_KEY must be 32 bytes, base64-encoded');
  if (env.STORAGE_DRIVER === 's3' && !env.S3_BUCKET) throw new Error('S3_BUCKET is required when STORAGE_DRIVER=s3');
  if (env.PUSH_DRIVER === 'fcm' && !env.FCM_SERVICE_ACCOUNT_B64) throw new Error('FCM_SERVICE_ACCOUNT_B64 is required when PUSH_DRIVER=fcm');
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
    storage: {
      driver: env.STORAGE_DRIVER === 's3' ? 's3' : 'local',
      dir: env.STORAGE_DIR ?? './.private-storage',
      bucket: env.S3_BUCKET,
      region: env.AWS_REGION ?? 'ap-south-1',
      kmsKeyId: env.S3_KMS_KEY_ID,
    },
    push: {
      driver: (env.PUSH_DRIVER as AppConfig['push']['driver']) ?? 'none',
      fcmServiceAccount: env.FCM_SERVICE_ACCOUNT_B64,
    },
    awsRegion: env.AWS_REGION ?? 'ap-south-1',
    publicUrl: (env.APP_PUBLIC_URL ?? 'http://localhost:3000').replace(/\/$/, ''),
  };
}

export const APP_CONFIG = Symbol('APP_CONFIG');
