import { Controller, Get, NotFoundException, Param, Res } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Response } from 'express';
import { AuditService } from '../audit/audit.service';
import { Public } from '../common/decorators';
import { StorageService } from './storage.service';

/**
 * Serves a private file for a signed, 5-minute link. The link itself is the authorisation; it is only
 * issued to the owner of the tenant after an ownership check, and every issue and fetch is audited.
 */
@Controller('files')
export class FilesController {
  constructor(private readonly storage: StorageService, private readonly audit: AuditService) {}

  @Public() @Throttle({ default: { limit: 30, ttl: 60_000 } }) @Get(':token')
  async get(@Param('token') token: string, @Res() res: Response) {
    const key = this.storage.verifyToken(token);
    if (!key) throw new NotFoundException({ code: 'NOT_FOUND', message: 'This link has expired' });
    const file = await this.storage.get(key).catch(() => null);
    if (!file) throw new NotFoundException({ code: 'NOT_FOUND', message: 'Not found' });
    await this.audit.log({ action: 'document.fetch', entityType: 'file', entityId: key.slice(0, 8) });
    res.set({
      'Content-Type': file.mime,
      'Content-Disposition': 'inline',
      'Cache-Control': 'no-store, private',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'",
    });
    res.send(file.data);
  }
}
