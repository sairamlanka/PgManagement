import { Transform } from 'class-transformer';
import { IsEmail, IsNotEmpty, IsOptional, IsString, Matches, MaxLength, MinLength } from 'class-validator';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);
const lower = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim().toLowerCase() : value);

export const PASSWORD_RULE = /^(?=.*[A-Za-z])(?=.*\d).{10,128}$/;
export const PASSWORD_MESSAGE = 'Password must be 10 to 128 characters and include a letter and a number';
/** Indian mobile number, stored as +91XXXXXXXXXX. */
export const PHONE_RULE = /^\+91[6-9]\d{9}$/;

export function normalisePhone(value: unknown): unknown {
  if (typeof value !== 'string') return value;
  const digits = value.replace(/[^\d+]/g, '');
  if (/^[6-9]\d{9}$/.test(digits)) return `+91${digits}`;
  if (/^91[6-9]\d{9}$/.test(digits)) return `+${digits}`;
  return digits;
}

export class RegisterOwnerDto {
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(100)
  fullName: string;

  @Transform(lower) @IsEmail() @MaxLength(254)
  email: string;

  @Transform(({ value }) => normalisePhone(value)) @Matches(PHONE_RULE, { message: 'Enter a valid Indian mobile number' })
  phone: string;

  @IsString() @Matches(PASSWORD_RULE, { message: PASSWORD_MESSAGE })
  password: string;

  @IsOptional() @Transform(trim) @IsString() @MaxLength(120)
  businessName?: string;
}

export class LoginDto {
  /** Email address or mobile number. */
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(254)
  identifier: string;

  @IsString() @IsNotEmpty() @MaxLength(128)
  password: string;

  @IsOptional() @IsString() @MaxLength(120)
  device?: string;
}

export class RefreshDto {
  @IsString() @IsNotEmpty() @MaxLength(200)
  refreshToken: string;
}

export class ForgotPasswordDto {
  @Transform(trim) @IsString() @IsNotEmpty() @MaxLength(254)
  identifier: string;
}

export class TokenPasswordDto {
  @IsString() @IsNotEmpty() @MaxLength(200)
  token: string;

  @IsString() @Matches(PASSWORD_RULE, { message: PASSWORD_MESSAGE })
  password: string;
}

export class ActivateDto extends TokenPasswordDto {
  /** Tenant accepts the privacy notice when activating (DPDP consent). */
  @Matches(/^true$/, { message: 'You must accept the privacy notice' })
  @Transform(({ value }) => String(value))
  acceptPrivacyNotice: string;
}

export class VerifyEmailDto {
  @IsString() @IsNotEmpty() @MaxLength(200)
  token: string;
}

export class ChangePasswordDto {
  @IsString() @IsNotEmpty() @MaxLength(128)
  currentPassword: string;

  @IsString() @Matches(PASSWORD_RULE, { message: PASSWORD_MESSAGE })
  newPassword: string;
}
