import { Global, Module } from '@nestjs/common';
import { NotificationsController } from './notifications.controller';
import { NotificationsService } from './notifications.service';
import { PushService } from './push.service';
import { RemindersService } from './reminders.service';

@Global()
@Module({ controllers: [NotificationsController], providers: [NotificationsService, PushService, RemindersService], exports: [NotificationsService, PushService, RemindersService] })
export class NotificationsModule {}
