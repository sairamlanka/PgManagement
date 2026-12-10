import { Module } from '@nestjs/common';
import { AuthController } from './auth.controller';
import { AuthTokensService } from './auth-tokens.service';
import { AuthService } from './auth.service';

@Module({
  controllers: [AuthController],
  providers: [AuthService, AuthTokensService],
  exports: [AuthService, AuthTokensService],
})
export class AuthModule {}
