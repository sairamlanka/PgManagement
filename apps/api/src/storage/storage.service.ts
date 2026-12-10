import { Inject, Injectable } from '@nestjs/common';
import { createHmac } from 'crypto';
import { promises as fs } from 'fs';
import { join } from 'path';
import { decryptField, encryptField, randomToken, safeEqual } from '../common/crypto.util';
import { APP_CONFIG, AppConfig } from '../config/config';
import { AllowedMime } from './file-type';

export interface StoredObject {
  key: string;
}

/**
 * Private document storage. Files are encrypted with AES-256-GCM before they touch disk and stored under
 * random, unguessable keys outside any web root. Access is only through short-lived signed links.
 *
 * This local-disk driver is for development and single-server deployments. In production, swap in an
 * S3 driver (private bucket, SSE-KMS, pre-signed GET URLs) behind the same interface.
 */
@Injectable()
export class StorageService {
  constructor(@Inject(APP_CONFIG) private readonly config: AppConfig) {}

  private path(key: string) {
    if (!/^[A-Za-z0-9_-]{20,}$/.test(key)) throw new Error('Invalid storage key');
    return join(this.config.storageDir, key);
  }

  async put(data: Buffer, mime: AllowedMime): Promise<StoredObject> {
    await fs.mkdir(this.config.storageDir, { recursive: true, mode: 0o700 });
    const key = randomToken(24);
    const payload = encryptField(JSON.stringify({ mime, data: data.toString('base64') }), this.config.fieldEncryptionKey);
    await fs.writeFile(this.path(key), payload, { mode: 0o600, flag: 'wx' });
    return { key };
  }

  async get(key: string): Promise<{ mime: AllowedMime; data: Buffer }> {
    const payload = await fs.readFile(this.path(key), 'utf8');
    const { mime, data } = JSON.parse(decryptField(payload, this.config.fieldEncryptionKey));
    return { mime, data: Buffer.from(data, 'base64') };
  }

  /** Overwrites then removes the file so the ciphertext doesn't linger. */
  async delete(key: string): Promise<void> {
    const p = this.path(key);
    try {
      const { size } = await fs.stat(p);
      await fs.writeFile(p, Buffer.alloc(size));
      await fs.unlink(p);
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== 'ENOENT') throw e;
    }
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
