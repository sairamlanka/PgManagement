import { Inject, Injectable, Logger } from '@nestjs/common';
import { createSign } from 'crypto';
import { APP_CONFIG, AppConfig } from '../config/config';

export interface PushMessage {
  title: string;
  body: string;
  /** Small routing hints for the app (type, ids). No personal data. */
  data: Record<string, string>;
}

export interface PushResult {
  /** Tokens the push service says are gone (app uninstalled); the caller deletes them. */
  invalidTokens: string[];
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

/**
 * Sends push notifications through Firebase Cloud Messaging (HTTP v1). The service-account key stays on the
 * server; the app only ever holds its own device token. "memory" keeps messages for tests, "none" drops them.
 */
@Injectable()
export class PushService {
  private readonly logger = new Logger('Push');
  readonly sent: { token: string; message: PushMessage }[] = [];
  private account?: ServiceAccount;
  private accessToken?: { value: string; expiresAt: number };

  constructor(@Inject(APP_CONFIG) private readonly config: AppConfig) {
    if (config.push.driver === 'fcm') {
      this.account = JSON.parse(Buffer.from(config.push.fcmServiceAccount!, 'base64').toString('utf8'));
    }
  }

  async send(tokens: string[], message: PushMessage): Promise<PushResult> {
    const invalidTokens: string[] = [];
    if (!tokens.length) return { invalidTokens };
    switch (this.config.push.driver) {
      case 'memory':
        for (const token of tokens) this.sent.push({ token, message });
        return { invalidTokens };
      case 'fcm':
        break;
      default:
        return { invalidTokens };
    }
    const auth = await this.bearer();
    const url = `https://fcm.googleapis.com/v1/projects/${this.account!.project_id}/messages:send`;
    await Promise.all(
      tokens.map(async (token) => {
        const res = await fetch(url, {
          method: 'POST',
          headers: { Authorization: `Bearer ${auth}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({
            message: {
              token,
              notification: { title: message.title, body: message.body },
              data: message.data,
              android: { priority: 'high' },
            },
          }),
        });
        if (res.ok) return;
        const err = (await res.json().catch(() => ({}))) as { error?: { status?: string; details?: { errorCode?: string }[] } };
        const reason = err.error?.details?.find((d) => d.errorCode)?.errorCode ?? err.error?.status;
        if (res.status === 404 || reason === 'UNREGISTERED' || reason === 'INVALID_ARGUMENT') invalidTokens.push(token);
        else this.logger.warn(`FCM send failed: ${res.status} ${reason ?? ''}`);
      }),
    );
    return { invalidTokens };
  }

  /** OAuth2 access token from the service account (JWT bearer grant), cached until shortly before expiry. */
  private async bearer(): Promise<string> {
    if (this.accessToken && this.accessToken.expiresAt > Date.now() + 60_000) return this.accessToken.value;
    const now = Math.floor(Date.now() / 1000);
    const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const unsigned = `${b64({ alg: 'RS256', typ: 'JWT' })}.${b64({
      iss: this.account!.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    })}`;
    const sig = createSign('RSA-SHA256').update(unsigned).sign(this.account!.private_key, 'base64url');
    const res = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${sig}` }),
    });
    if (!res.ok) throw new Error(`FCM auth failed: ${res.status}`);
    const json = (await res.json()) as { access_token: string; expires_in: number };
    this.accessToken = { value: json.access_token, expiresAt: Date.now() + json.expires_in * 1000 };
    return json.access_token;
  }
}
