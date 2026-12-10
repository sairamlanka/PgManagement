import {
  Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Query, UploadedFile, UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { Role } from '@prisma/client';
import { memoryStorage } from 'multer';
import { AuthUser, CurrentUser, Roles } from '../common/decorators';
import { MAX_ID_FILE_BYTES } from '../storage/file-type';
import { CheckoutDto, CreateTenantDto, IdDocumentParams, MoveTenantDto, TenantQueryDto, UpdateTenantDto } from './dto/tenants.dto';
import { TenantsService } from './tenants.service';

const uuid = new ParseUUIDPipe({ version: '4' });

@Roles(Role.OWNER)
@Controller('owner/tenants')
export class TenantsController {
  constructor(private readonly svc: TenantsService) {}

  @Post()
  create(@CurrentUser() u: AuthUser, @Body() dto: CreateTenantDto) {
    return this.svc.create(u.userId, dto);
  }

  @Get()
  list(@CurrentUser() u: AuthUser, @Query() q: TenantQueryDto) {
    return this.svc.list(u.userId, q);
  }

  @Get(':id')
  detail(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    return this.svc.detail(u.userId, id);
  }

  @Patch(':id')
  update(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: UpdateTenantDto) {
    return this.svc.update(u.userId, id, dto);
  }

  @Post(':id/resend-invite') @HttpCode(204)
  async resend(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.svc.resendInvite(u.userId, id);
  }

  @Post(':id/move') @HttpCode(200)
  move(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: MoveTenantDto) {
    return this.svc.move(u.userId, id, dto);
  }

  @Post(':id/checkout') @HttpCode(200)
  checkout(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: CheckoutDto) {
    return this.svc.checkout(u.userId, id, dto);
  }

  @Post(':id/deactivate') @HttpCode(200)
  deactivate(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    return this.svc.deactivate(u.userId, id);
  }

  @Post(':id/id-documents/:side')
  @UseInterceptors(FileInterceptor('file', { storage: memoryStorage(), limits: { fileSize: MAX_ID_FILE_BYTES, files: 1 } }))
  upload(
    @CurrentUser() u: AuthUser,
    @Param() p: IdDocumentParams,
    @UploadedFile() file: Express.Multer.File | undefined,
  ) {
    return this.svc.uploadIdDocument(u.userId, p.id, p.side, file);
  }

  @Get(':id/id-documents/:side')
  link(@CurrentUser() u: AuthUser, @Param() p: IdDocumentParams) {
    return this.svc.idDocumentLink(u.userId, p.id, p.side);
  }

  @Delete(':id/id-documents/:side') @HttpCode(204)
  async remove(@CurrentUser() u: AuthUser, @Param() p: IdDocumentParams) {
    await this.svc.deleteIdDocument(u.userId, p.id, p.side);
  }
}
