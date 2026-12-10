import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { InvoiceStatus, Role } from '@prisma/client';
import { IsEnum, IsOptional, IsUUID, Matches } from 'class-validator';
import { AuthUser, CurrentUser, Roles } from '../common/decorators';
import { currentPeriod, PERIOD_RULE } from '../common/period';
import { InvoicesService } from './invoices.service';

class InvoiceQueryDto {
  @IsOptional() @Matches(PERIOD_RULE, { message: 'Period must be YYYY-MM' })
  period?: string;

  @IsOptional() @IsEnum(InvoiceStatus)
  status?: InvoiceStatus;

  @IsOptional() @IsUUID()
  propertyId?: string;

  @IsOptional() @IsUUID()
  tenantId?: string;
}

class GenerateDto {
  @IsOptional() @Matches(PERIOD_RULE, { message: 'Period must be YYYY-MM' })
  period?: string;
}

const uuid = new ParseUUIDPipe({ version: '4' });

@Roles(Role.OWNER)
@Controller('owner/invoices')
export class OwnerInvoicesController {
  constructor(private readonly invoices: InvoicesService) {}

  @Get()
  list(@CurrentUser() u: AuthUser, @Query() q: InvoiceQueryDto) {
    return this.invoices.listForOwner(u.userId, q);
  }

  /** Generates the period's invoices for this owner now (also runs automatically every day). */
  @Post('generate') @HttpCode(200)
  async generate(@CurrentUser() u: AuthUser, @Body() dto: GenerateDto) {
    const period = dto.period ?? currentPeriod();
    return { period, created: await this.invoices.generateForPeriod(period, u.userId) };
  }

  @Post(':id/void') @HttpCode(204)
  async void(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.invoices.void(u.userId, id);
  }
}
