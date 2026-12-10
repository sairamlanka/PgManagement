import { Controller, Get, Param, ParseUUIDPipe, Query } from '@nestjs/common';
import { Role } from '@prisma/client';
import { IsOptional, IsUUID } from 'class-validator';
import { AuthUser, CurrentUser, Roles } from '../common/decorators';
import { InvoicesService } from '../invoices/invoices.service';
import { DashboardService } from './dashboard.service';

class DashboardQuery {
  @IsOptional() @IsUUID()
  propertyId?: string;
}

@Controller()
export class DashboardController {
  constructor(private readonly svc: DashboardService, private readonly invoices: InvoicesService) {}

  @Roles(Role.OWNER) @Get('owner/dashboard')
  owner(@CurrentUser() u: AuthUser, @Query() q: DashboardQuery) {
    return this.svc.owner(u.userId, q.propertyId);
  }

  @Roles(Role.TENANT) @Get('tenant/home')
  home(@CurrentUser() u: AuthUser) {
    return this.svc.tenantHome(u.userId);
  }

  @Roles(Role.TENANT) @Get('tenant/invoices')
  async myInvoices(@CurrentUser() u: AuthUser) {
    return this.invoices.listForTenant(await this.svc.tenantIdFor(u.userId));
  }

  @Roles(Role.TENANT) @Get('tenant/invoices/:id')
  async myInvoice(@CurrentUser() u: AuthUser, @Param('id', new ParseUUIDPipe({ version: '4' })) id: string) {
    return this.invoices.getForTenant(await this.svc.tenantIdFor(u.userId), id);
  }
}
