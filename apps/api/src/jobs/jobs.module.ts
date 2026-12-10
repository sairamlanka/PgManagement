import { Module } from '@nestjs/common';
import { ScheduleModule } from '@nestjs/schedule';
import { InvoicesModule } from '../invoices/invoices.module';
import { TenantsModule } from '../tenants/tenants.module';
import { JobsScheduler } from './jobs.scheduler';

@Module({ imports: [ScheduleModule.forRoot(), InvoicesModule, TenantsModule], providers: [JobsScheduler] })
export class JobsModule {}
