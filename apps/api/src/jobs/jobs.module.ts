import { Module } from '@nestjs/common';
import { ScheduleModule } from '@nestjs/schedule';
import { InvoicesModule } from '../invoices/invoices.module';
import { PaymentsModule } from '../payments/payments.module';
import { TenantsModule } from '../tenants/tenants.module';
import { JobsScheduler } from './jobs.scheduler';

@Module({ imports: [ScheduleModule.forRoot(), InvoicesModule, TenantsModule, PaymentsModule], providers: [JobsScheduler] })
export class JobsModule {}
