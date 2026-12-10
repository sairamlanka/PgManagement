import { Body, Controller, Get, Headers, HttpCode, Param, ParseUUIDPipe, Post, Query, Res } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Role } from '@prisma/client';
import { Response } from 'express';
import { AuthUser, CurrentUser, Roles } from '../common/decorators';
import {
  ConfirmOrderDto, CreatePaymentOrderDto, LedgerQueryDto, OfflinePaymentDto, OwnerOrdersQueryDto, PayeeLookupDto, RejectOrderDto, SubmitUtrDto,
} from './dto/payments.dto';
import { PaymentsService } from './payments.service';

const uuid = new ParseUUIDPipe({ version: '4' });

async function sendPdf(res: Response, file: { filename: string; pdf: Buffer }) {
  res.set({
    'Content-Type': 'application/pdf',
    'Content-Disposition': `attachment; filename="${file.filename}"`,
    'Cache-Control': 'no-store, private',
  });
  res.send(file.pdf);
}

@Roles(Role.TENANT)
@Controller('tenant')
export class TenantPaymentsController {
  constructor(private readonly svc: PaymentsService) {}

  /** Exact match only and tightly rate-limited, so it can't be used to browse other tenants. */
  @Throttle({ default: { limit: 10, ttl: 3_600_000 } })
  @Get('payees/lookup')
  lookup(@CurrentUser() u: AuthUser, @Query() q: PayeeLookupDto) {
    return this.svc.lookupPayee(u.userId, q);
  }

  @Post('payment-orders')
  create(@CurrentUser() u: AuthUser, @Body() dto: CreatePaymentOrderDto, @Headers('idempotency-key') key?: string) {
    return this.svc.createOrder(u.userId, dto.invoiceIds, key);
  }

  @Get('payment-orders')
  list(@CurrentUser() u: AuthUser) {
    return this.svc.ordersForPayer(u.userId);
  }

  @Get('payment-orders/:id')
  get(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    return this.svc.orderForPayer(u.userId, id);
  }

  @Post('payment-orders/:id/utr') @HttpCode(200)
  utr(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: SubmitUtrDto) {
    return this.svc.submitUtr(u.userId, id, dto.utr);
  }

  @Post('payment-orders/:id/cancel') @HttpCode(204)
  async cancel(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.svc.cancelOrder(u.userId, id);
  }

  @Get('payments')
  history(@CurrentUser() u: AuthUser) {
    return this.svc.tenantHistory(u.userId);
  }

  @Get('receipts/:id/pdf')
  async receipt(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Res() res: Response) {
    await sendPdf(res, await this.svc.receiptPdf(u.userId, id));
  }
}

@Roles(Role.OWNER)
@Controller('owner')
export class OwnerPaymentsController {
  constructor(private readonly svc: PaymentsService) {}

  @Get('payment-orders')
  orders(@CurrentUser() u: AuthUser, @Query() q: OwnerOrdersQueryDto) {
    return this.svc.ordersForOwner(u.userId, q.status);
  }

  @Post('payment-orders/:id/confirm') @HttpCode(200)
  confirm(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: ConfirmOrderDto) {
    return this.svc.confirm(u.userId, id, dto);
  }

  @Post('payment-orders/:id/reject') @HttpCode(200)
  reject(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: RejectOrderDto) {
    return this.svc.reject(u.userId, id, dto.reason);
  }

  @Post('payments/offline')
  offline(@CurrentUser() u: AuthUser, @Body() dto: OfflinePaymentDto) {
    return this.svc.recordOffline(u.userId, dto);
  }

  @Get('payments')
  ledger(@CurrentUser() u: AuthUser, @Query() q: LedgerQueryDto) {
    return this.svc.ledger(u.userId, q.from, q.to);
  }

  @Get('receipts/:id/pdf')
  async receipt(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Res() res: Response) {
    await sendPdf(res, await this.svc.receiptPdf(u.userId, id));
  }
}
