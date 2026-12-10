import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { currentPeriod } from '../common/period';
import { TenantsService } from '../tenants/tenants.service';
import { InvoicesService } from '../invoices/invoices.service';

/** Background jobs. Times are India time. Each job is idempotent, so a re-run or a second instance is harmless. */
@Injectable()
export class JobsScheduler {
  private readonly logger = new Logger('Jobs');

  constructor(private readonly invoices: InvoicesService, private readonly tenants: TenantsService) {}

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
}
