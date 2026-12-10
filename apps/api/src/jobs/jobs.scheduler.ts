import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { currentPeriod } from '../common/period';
import { TenantsService } from '../tenants/tenants.service';
import { InvoicesService } from '../invoices/invoices.service';
import { PaymentsService } from '../payments/payments.service';
import { RemindersService } from '../notifications/reminders.service';

/** Background jobs. Times are India time. Each job is idempotent, so a re-run or a second instance is harmless. */
@Injectable()
export class JobsScheduler {
  private readonly logger = new Logger('Jobs');

  constructor(
    private readonly invoices: InvoicesService,
    private readonly tenants: TenantsService,
    private readonly payments: PaymentsService,
    private readonly reminders: RemindersService,
  ) {}

  /** 00:30 on the 1st, plus a daily catch-up so new tenants and missed runs are covered. */
  @Cron('30 0 * * *', { timeZone: 'Asia/Kolkata', disabled: process.env.JOBS_DISABLED === 'true' })
  async monthlyInvoices() {
    const created = await this.invoices.generateForPeriod(currentPeriod());
    if (created) this.logger.log(`Invoice job created ${created} invoices`);
  }

  @Cron('0 3 * * *', { timeZone: 'Asia/Kolkata', disabled: process.env.JOBS_DISABLED === 'true' })
  async idRetention() {
    const purged = await this.tenants.purgeExpiredIdDocuments();
    if (purged) this.logger.log(`Retention job purged ID images for ${purged} tenants`);
  }

  /** Hourly: release payment orders that never got a UTR so their invoices can be paid again. */
  @Cron('15 * * * *', { timeZone: 'Asia/Kolkata', disabled: process.env.JOBS_DISABLED === 'true' })
  async expireOrders() {
    const n = await this.payments.expireStaleOrders();
    if (n) this.logger.log(`Expired ${n} unpaid payment orders`);
  }

  /** 10:00 every day: rent due and overdue reminders, and owners' unconfirmed payments. */
  @Cron('0 10 * * *', { timeZone: 'Asia/Kolkata', disabled: process.env.JOBS_DISABLED === 'true' })
  async dailyReminders() {
    const tenants = await this.reminders.sendDueReminders();
    const owners = await this.reminders.sendOwnerPendingReminders();
    if (tenants || owners) this.logger.log(`Reminders sent: ${tenants} rent, ${owners} owner`);
  }
}
