import { DeleteObjectCommand, GetObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { promises as fs } from 'fs';
import { join } from 'path';

/**
 * Where encrypted blobs live. StorageService encrypts before calling put and decrypts after get,
 * so a backend only ever sees ciphertext.
 */
export interface BlobStore {
  put(key: string, body: string): Promise<void>;
  get(key: string): Promise<string>;
  delete(key: string): Promise<void>;
}

export class NotFoundBlob extends Error {}

/** Local disk, for development and single-server installs. Files are 0600 in a 0700 folder. */
export class LocalBlobStore implements BlobStore {
  constructor(private readonly dir: string) {}

  async put(key: string, body: string) {
    await fs.mkdir(this.dir, { recursive: true, mode: 0o700 });
    await fs.writeFile(join(this.dir, key), body, { mode: 0o600, flag: 'wx' });
  }

  async get(key: string) {
    try {
      return await fs.readFile(join(this.dir, key), 'utf8');
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === 'ENOENT') throw new NotFoundBlob();
      throw e;
    }
  }

  /** Overwrites then removes the file so the ciphertext doesn't linger on disk. */
  async delete(key: string) {
    const p = join(this.dir, key);
    try {
      const { size } = await fs.stat(p);
      await fs.writeFile(p, Buffer.alloc(size));
      await fs.unlink(p);
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== 'ENOENT') throw e;
    }
  }
}

/**
 * Private S3 bucket. The bucket must block all public access; objects are additionally encrypted at rest
 * with SSE-KMS. Credentials come from the instance or task role, never from the app's config files.
 */
export class S3BlobStore implements BlobStore {
  private readonly s3: S3Client;

  constructor(private readonly bucket: string, region: string, private readonly kmsKeyId?: string, client?: S3Client) {
    this.s3 = client ?? new S3Client({ region });
  }

  async put(key: string, body: string) {
    await this.s3.send(
      new PutObjectCommand({
        Bucket: this.bucket,
        Key: `private/${key}`,
        Body: body,
        ContentType: 'application/octet-stream',
        ServerSideEncryption: 'aws:kms',
        SSEKMSKeyId: this.kmsKeyId,
        IfNoneMatch: '*',
      }),
    );
  }

  async get(key: string) {
    try {
      const out = await this.s3.send(new GetObjectCommand({ Bucket: this.bucket, Key: `private/${key}` }));
      return await out.Body!.transformToString('utf8');
    } catch (e) {
      if ((e as { name?: string }).name === 'NoSuchKey') throw new NotFoundBlob();
      throw e;
    }
  }

  async delete(key: string) {
    await this.s3.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: `private/${key}` }));
  }
}
