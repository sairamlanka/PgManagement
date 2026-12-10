import { Inject, Injectable } from '@nestjs/common';
import { createHmac } from 'crypto';
import { decryptField, encryptField, randomToken, safeEqual } from '../common/crypto.util';
import { APP_CONFIG, AppConfig } from '../config/config';
import { AllowedMime } from './file-type';
import { BlobStore, LocalBlobStore, S3BlobStore } from './blob-store';

export interface StoredObject {
  key: string;
}

/**
 * Private document storage. Files are encrypted with AES-256-GCM before they leave this process and stored
 * under random, unguessable keys, on local disk or in a private S3 bucket (STORAGE_DRIVER). They are never
 * served from a public URL: access is only through short-lived signed links checked by this API.
 */
@Injectable()
export class StorageService {
  private readonly store: BlobStore;

  constructor(@Inject(APP_CONFIG) private readonly config: AppConfig) {
    this.store =
      config.storage.driver === 's3'
        ? new S3BlobStore(config.storage.bucket!, config.storage.region!, config.storage.kmsKeyId)
        : new LocalBlobStore(config.storage.dir);
  }

  private checkKey(key: string) {
    if (!/^[A-Za-z0-9_-]{20,}$/.test(key)) throw new Error('Invalid storage key');
    return key;
  }

  async put(data: Buffer, mime: AllowedMime): Promise<StoredObject> {
    const key = randomToken(24);
    const payload = encryptField(JSON.stringify({ mime, data: data.toString('base64') }), this.config.fieldEncryptionKey);
    await this.store.put(key, payload);
    return { key };
  }

  async get(key: string): Promise<{ mime: AllowedMime; data: Buffer }> {
    const payload = await this.store.get(this.checkKey(key));
    const { mime, data } = JSON.parse(decryptField(payload, this.config.fieldEncryptionKey));
    return { mime, data: Buffer.from(data, 'base64') };
  }

  async delete(key: string): Promise<void> {
    await this.store.delete(this.checkKey(key));
  }

  /** Signed, expiring token for a single object: key.expiry.signature (base64url). */
  signedToken(key: string, ttlSec = 300): { token: string; expiresAt: Date } {
    const exp = Math.floor(Date.now() / 1000) + ttlSec;
    const sig = this.sign(`${key}.${exp}`);
    return { token: `${key}.${exp}.${sig}`, expiresAt: new Date(exp * 1000) };
  }

  verifyToken(token: string): string | null {
    const [key, exp, sig] = token.split('.');
    if (!key || !exp || !sig) return null;
    if (!safeEqual(sig, this.sign(`${key}.${exp}`))) return null;
    if (Number(exp) * 1000 < Date.now()) return null;
    return key;
  }

  private sign(value: string) {
    return createHmac('sha256', this.config.fieldEncryptionKey).update(`file:${value}`).digest('base64url');
  }
}
