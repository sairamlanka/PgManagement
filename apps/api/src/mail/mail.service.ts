import { Inject, Injectable, Logger } from '@nestjs/common';
import { SESv2Client, SendEmailCommand } from '@aws-sdk/client-sesv2';
import { APP_CONFIG, AppConfig } from '../config/config';

export interface OutgoingMail {
  to: string;
  subject: string;
  text: string;
  /** Template id, kept for tests and analytics; never contains personal data. */
  template: string;
  /** Action link (invite, reset). Not logged. */
  link?: string;
}

/**
 * Mail sender. "console" logs a redacted summary for local dev, "memory" keeps messages for tests.
 * An SES transport plugs in here for production.
 */
@Injectable()
export class MailService {
  private readonly logger = new Logger('Mail');
  readonly outbox: OutgoingMail[] = [];

  private ses?: SESv2Client;

  constructor(@Inject(APP_CONFIG) private readonly config: AppConfig) {}

  async send(mail: OutgoingMail): Promise<void> {
    switch (this.config.mailTransport) {
      case 'memory':
        this.outbox.push(mail);
        return;
      case 'console':
        this.outbox.push(mail);
        this.logger.log(`template=${mail.template} subject="${mail.subject}" (link available in dev outbox)`);
        return;
      case 'ses':
        this.ses ??= new SESv2Client({ region: this.config.awsRegion });
        await this.ses.send(
          new SendEmailCommand({
            FromEmailAddress: this.config.mailFrom,
            Destination: { ToAddresses: [mail.to] },
            Content: { Simple: { Subject: { Data: mail.subject, Charset: 'UTF-8' }, Body: { Text: { Data: mail.text, Charset: 'UTF-8' } } } },
          }),
        );
        return;
      default:
        throw new Error(`Mail transport ${this.config.mailTransport} not configured`);
    }
  }

  inviteEmail(to: string, name: string, propertyName: string, link: string): OutgoingMail {
    return {
      to,
      template: 'tenant-invite',
      link,
      subject: `You're invited to ${propertyName} on PG Manager`,
      text: `Hi ${name},\n\nYour PG owner has registered you at ${propertyName}. Set your password within 72 hours to activate your account:\n\n${link}\n\nIf you weren't expecting this, you can ignore this email.`,
    };
  }

  resetEmail(to: string, link: string): OutgoingMail {
    return {
      to,
      template: 'password-reset',
      link,
      subject: 'Reset your PG Manager password',
      text: `Use this link within 30 minutes to reset your password:\n\n${link}\n\nIf you didn't ask for this, you can ignore this email; your password is unchanged.`,
    };
  }

  verifyEmail(to: string, link: string): OutgoingMail {
    return {
      to,
      template: 'verify-email',
      link,
      subject: 'Verify your PG Manager email',
      text: `Confirm your email address:\n\n${link}`,
    };
  }

  /** Plain notification email. Bodies never carry ID numbers, UTRs, tokens or links that sign the user in. */
  notificationEmail(to: string, type: string, title: string, body: string): OutgoingMail {
    return {
      to,
      template: `notify-${type}`,
      subject: title,
      text: `${body}\n\nOpen the PG Manager app for details.`,
    };
  }
}
