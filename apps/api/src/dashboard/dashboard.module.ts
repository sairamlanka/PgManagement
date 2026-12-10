import { Module } from '@nestjs/common';
import { InvoicesModule } from '../invoices/invoices.module';
import { DashboardController } from './dashboard.controller';
import { DashboardService } from './dashboard.service';

@Module({ imports: [InvoicesModule], controllers: [DashboardController], providers: [DashboardService] })
export class DashboardModule {}
