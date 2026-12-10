import { Module } from '@nestjs/common';
import { OwnerInvoicesController } from './invoices.controller';
import { InvoicesService } from './invoices.service';

@Module({ controllers: [OwnerInvoicesController], providers: [InvoicesService], exports: [InvoicesService] })
export class InvoicesModule {}
