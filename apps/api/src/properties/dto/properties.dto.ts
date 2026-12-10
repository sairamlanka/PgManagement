import { Transform, Type } from 'class-transformer';
import { IsEnum, IsIn, IsInt, IsNotEmpty, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';
import { BedStatus } from '@prisma/client';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);
/** Upper bound for a monthly rent: ₹10,00,000 in paise. */
const MAX_RENT_PAISE = 100_000_000;
export const UPI_VPA_RULE = /^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z][a-zA-Z0-9]{1,63}$/;

export class CreatePropertyDto {
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(120)
  name: string;

  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(300)
  address: string;

  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(80)
  city: string;

  /** Day of month rent falls due (1-28). */
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(28)
  rentDueDay?: number;
}

export class UpdatePropertyDto {
  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(120)
  name?: string;

  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(300)
  address?: string;

  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(80)
  city?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(28)
  rentDueDay?: number;
}

export class SetUpiDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim().toLowerCase() : value))
  @Matches(UPI_VPA_RULE, { message: 'Enter a valid UPI ID, like name@bank' })
  upiVpa: string;

  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(60)
  upiPayeeName: string;
}

export class CreateRoomDto {
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(20)
  roomNumber: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(-2) @Max(200)
  floor?: number;

  /** Number of beds to create now (labelled A, B, C...). */
  @Type(() => Number) @IsInt() @Min(1) @Max(20)
  bedCount: number;

  /** Monthly rent per bed in paise. */
  @Type(() => Number) @IsInt() @Min(0) @Max(MAX_RENT_PAISE)
  rentPaise: number;
}

export class UpdateRoomDto {
  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(20)
  roomNumber?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(-2) @Max(200)
  floor?: number;

  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(MAX_RENT_PAISE)
  rentPaise?: number;
}

export class AddBedDto {
  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(10)
  label?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(MAX_RENT_PAISE)
  rentOverridePaise?: number;
}

export class UpdateBedDto {
  /** Owners may set these by hand; OCCUPIED is only set by tenant allocation. */
  @IsOptional() @IsIn([BedStatus.AVAILABLE, BedStatus.RESERVED, BedStatus.MAINTENANCE])
  status?: BedStatus;

  /** Bed-specific rent in paise; null clears it and the room rent applies. */
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(MAX_RENT_PAISE)
  rentOverridePaise?: number | null;

  @IsOptional() @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(10)
  label?: string;
}

export class BedQueryDto {
  @IsOptional() @IsUUID()
  propertyId?: string;

  @IsOptional() @IsEnum(BedStatus)
  status?: BedStatus;
}
