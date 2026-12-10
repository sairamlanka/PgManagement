import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsIn, IsISO8601, IsInt, IsOptional, IsString, Length, Max, Min } from 'class-validator';
import { AuthUser, CurrentUser } from '../common/decorators';
import { NotificationsService } from './notifications.service';

class ListQuery {
  @IsOptional() @IsISO8601()
  before?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100)
  limit?: number;
}

class DeviceDto {
  @IsString() @Length(20, 4096)
  fcmToken!: string;

  @IsIn(['android', 'ios'])
  platform!: string;
}

class RemoveDeviceDto {
  @IsString() @Length(20, 4096)
  fcmToken!: string;
}

/** Inbox and device registration for both roles. Every query is scoped to the signed-in user. */
@Controller()
export class NotificationsController {
  constructor(private readonly svc: NotificationsService) {}

  @Get('notifications')
  list(@CurrentUser() u: AuthUser, @Query() q: ListQuery) {
    return this.svc.list(u.userId, q.before, q.limit);
  }

  @Get('notifications/unread-count')
  unread(@CurrentUser() u: AuthUser) {
    return this.svc.unreadCount(u.userId);
  }

  @Post('notifications/read-all') @HttpCode(204)
  readAll(@CurrentUser() u: AuthUser) {
    return this.svc.markAllRead(u.userId);
  }

  @Post('notifications/:id/read') @HttpCode(204)
  read(@CurrentUser() u: AuthUser, @Param('id', new ParseUUIDPipe({ version: '4' })) id: string) {
    return this.svc.markRead(u.userId, id);
  }

  @Post('devices') @HttpCode(204)
  register(@CurrentUser() u: AuthUser, @Body() dto: DeviceDto) {
    return this.svc.registerDevice(u.userId, dto.fcmToken, dto.platform);
  }

  @Delete('devices') @HttpCode(204)
  remove(@CurrentUser() u: AuthUser, @Body() dto: RemoveDeviceDto) {
    return this.svc.removeDevice(u.userId, dto.fcmToken);
  }
}
