import { Body, Controller, Get, HttpCode, Post, Query, Req } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Request } from 'express';
import { AuthUser, CurrentUser, Public } from '../common/decorators';
import { AuthService, RequestMeta } from './auth.service';
import {
  ActivateDto,
  ChangePasswordDto,
  ForgotPasswordDto,
  LoginDto,
  RefreshDto,
  RegisterOwnerDto,
  TokenPasswordDto,
  VerifyEmailDto,
} from './dto/auth.dto';

export function metaOf(req: Request): RequestMeta {
  return { ip: req.ip, userAgent: req.headers['user-agent'] };
}

/** Tight limits on endpoints attackers like: 5 per minute per IP. */
const STRICT = { default: { limit: 5, ttl: 60_000 } };

@Controller()
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public() @Throttle(STRICT) @Post('auth/register-owner')
  register(@Body() dto: RegisterOwnerDto, @Req() req: Request) {
    return this.auth.registerOwner(dto, metaOf(req));
  }

  @Public() @Throttle(STRICT) @Post('auth/login') @HttpCode(200)
  login(@Body() dto: LoginDto, @Req() req: Request) {
    return this.auth.login(dto.identifier, dto.password, dto.device, metaOf(req));
  }

  @Public() @Post('auth/refresh') @HttpCode(200)
  refresh(@Body() dto: RefreshDto, @Req() req: Request) {
    return this.auth.refresh(dto.refreshToken, metaOf(req));
  }

  @Post('auth/logout') @HttpCode(204)
  async logout(@CurrentUser() user: AuthUser, @Req() req: Request) {
    await this.auth.logout(user.sessionId, user.userId, metaOf(req));
  }

  @Public() @Throttle(STRICT) @Post('auth/forgot-password') @HttpCode(202)
  async forgot(@Body() dto: ForgotPasswordDto, @Req() req: Request) {
    await this.auth.forgotPassword(dto.identifier, metaOf(req));
    return { message: 'If an account exists, a reset link has been sent.' };
  }

  @Public() @Throttle(STRICT) @Post('auth/reset-password') @HttpCode(204)
  async reset(@Body() dto: TokenPasswordDto, @Req() req: Request) {
    await this.auth.resetPassword(dto.token, dto.password, metaOf(req));
  }

  @Public() @Throttle(STRICT) @Get('auth/invite')
  invite(@Query('token') token: string) {
    return this.auth.inviteDetails(String(token ?? ''));
  }

  @Public() @Throttle(STRICT) @Post('auth/activate') @HttpCode(200)
  activate(@Body() dto: ActivateDto, @Req() req: Request) {
    return this.auth.activate(dto.token, dto.password, undefined, metaOf(req));
  }

  @Public() @Throttle(STRICT) @Post('auth/verify-email') @HttpCode(204)
  async verify(@Body() dto: VerifyEmailDto) {
    await this.auth.verifyEmail(dto.token);
  }

  @Post('auth/change-password') @HttpCode(204)
  async changePassword(@CurrentUser() user: AuthUser, @Body() dto: ChangePasswordDto, @Req() req: Request) {
    await this.auth.changePassword(user.userId, user.sessionId, dto.currentPassword, dto.newPassword, metaOf(req));
  }

  @Get('me')
  me(@CurrentUser() user: AuthUser) {
    return this.auth.me(user.userId);
  }
}
