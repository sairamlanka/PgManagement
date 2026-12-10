import { Transform, Type } from 'class-transformer';
import { IsDateString, IsEmail, IsEnum, IsIn, IsInt, IsNotEmpty, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';
import { IdType } from '@prisma/client';
import { normalisePhone, PHONE_RULE } from '../../auth/dto/auth.dto';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);
const lower = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim().toLowerCase() : value);

export class CreateTenantDto {
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(100)
  fullName: string;

  @Transform(({ value }) => normalisePhone(value)) @Matches(PHONE_RULE, { message: 'Enter a valid Indian mobile number' })
  phone: string;

  @Transform(lower) @IsEmail() @MaxLength(254)
  email: string;

  @IsUUID()
  bedId: string;

  /** Monthly rent in paise; defaults to the bed's rent. */
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(100_000_000)
  monthlyRentPaise?: number;

  /** YYYY-MM-DD */
  @IsDateString({ strict: true })
  joiningDate: string;

  @IsOptional() @IsEnum(IdType)
  idType?: IdType;

  /** Last 4 digits of the ID only. The full Aadhaar number is never accepted or stored. */
  @IsOptional() @Matches(/^\d{4}$/, { message: 'Enter only the last 4 digits' })
  idLast4?: string;
}

export class UpdateTenantDto {
  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(100)
  fullName?: string;

  @IsOptional() @Transform(({ value }) => normalisePhone(value)) @Matches(PHONE_RULE, { message: 'Enter a valid Indian mobile number' })
  phone?: string;

  /** Email can only change while the tenant hasn't activated yet (the invite is re-sent). */
  @IsOptional() @Transform(lower) @IsEmail() @MaxLength(254)
  email?: string;

  @IsOptional() @IsEnum(IdType)
  idType?: IdType;

  @IsOptional() @Matches(/^\d{4}$/, { message: 'Enter only the last 4 digits' })
  idLast4?: string;
}

export class TenantQueryDto {
  @IsOptional() @Transform(trim) @IsString() @MaxLength(100)
  q?: string;

  @IsOptional() @IsUUID()
  propertyId?: string;

  @IsOptional() @IsIn(['active', 'invited', 'checked_out', 'deactivated'])
  status?: 'active' | 'invited' | 'checked_out' | 'deactivated';
}

export class MoveTenantDto {
  @IsUUID()
  bedId: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(100_000_000)
  monthlyRentPaise?: number;
}

export class CheckoutDto {
  @IsDateString({ strict: true })
  checkoutDate: string;
}

export class IdDocumentParams {
  @IsUUID('4')
  id: string;

  @IsIn(['front', 'back'])
  side: 'front' | 'back';
}
