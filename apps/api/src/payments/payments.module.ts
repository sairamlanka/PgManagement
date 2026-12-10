import { Module } from '@nestjs/common';
import { OwnerPaymentsController, TenantPaymentsController } from './payments.controller';
import { PaymentsService } from './payments.service';

@Module({ controllers: [TenantPaymentsController, OwnerPaymentsController], providers: [PaymentsService], exports: [PaymentsService] })
export class PaymentsModule {}
