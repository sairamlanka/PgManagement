import { Transform, Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, ArrayUnique, IsDateString, IsIn, IsInt, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min, ValidateIf } from 'class-validator';
import { PaymentOrderStatus } from '@prisma/client';
import { normalisePhone } from '../../auth/dto/auth.dto';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);
/** UPI transaction reference (UTR / RRN) is 12 digits. */
export const UTR_RULE = /^\d{12}$/;

export class PayeeLookupDto {
  @IsOptional() @Transform(({ value }) => normalisePhone(value)) @Matches(/^\+91[6-9]\d{9}$/, { message: 'Enter a valid mobile number' })
  phone?: string;

  @ValidateIf((o) => !o.phone) @Transform(({ value }) => (typeof value === 'string' ? value.trim().toUpperCase() : value))
  @Matches(/^T[A-Z2-9]{7}$/, { message: 'Enter a mobile number or a tenant ID like T7K2Q9XM' })
  code?: string;
}

export class CreatePaymentOrderDto {
  @ArrayMinSize(1) @ArrayMaxSize(20) @ArrayUnique() @IsUUID('4', { each: true })
  invoiceIds: string[];
}

export class SubmitUtrDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.replace(/\s/g, '') : value))
  @Matches(UTR_RULE, { message: 'The UPI reference (UTR) is the 12-digit number shown in your UPI app' })
  utr: string;
}

export class ConfirmOrderDto {
  /** Amount actually received if it differs from the order total, in paise. */
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(1_000_000_000)
  amountReceivedPaise?: number;

  /** Owner can confirm an order the tenant didn't attach a UTR to (matched by amount and time). */
  @IsOptional() @Transform(({ value }) => (typeof value === 'string' ? value.replace(/\s/g, '') : value)) @Matches(UTR_RULE)
  utr?: string;
}

export class RejectOrderDto {
  @Transform(trim) @IsString() @MaxLength(200)
  reason: string;
}

export class OfflinePaymentDto {
  @IsUUID()
  invoiceId: string;

  @Type(() => Number) @IsInt() @Min(1) @Max(1_000_000_000)
  amountPaise: number;

  @IsIn(['CASH', 'BANK_TRANSFER', 'UPI'])
  method: 'CASH' | 'BANK_TRANSFER' | 'UPI';

  @IsOptional() @Transform(trim) @IsString() @MaxLength(40)
  reference?: string;

  @IsOptional() @Transform(trim) @IsString() @MaxLength(200)
  note?: string;
}

export class OwnerOrdersQueryDto {
  @IsOptional() @IsIn(Object.values(PaymentOrderStatus))
  status?: PaymentOrderStatus;
}

export class LedgerQueryDto {
  @IsOptional() @IsDateString({ strict: true })
  from?: string;

  @IsOptional() @IsDateString({ strict: true })
  to?: string;
}
