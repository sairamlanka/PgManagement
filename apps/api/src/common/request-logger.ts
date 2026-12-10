import { Logger } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { NextFunction, Request, Response } from 'express';

const logger = new Logger('HTTP');
const SAFE_ID = /^[A-Za-z0-9-]{8,64}$/;

/**
 * Access log that is safe by construction: it records the route pattern (e.g. /files/:token), never the real
 * path, query string, headers or body, so tokens, phone numbers and ID data can't end up in logs.
 * Also gives every request an id that error responses echo back.
 */
export function requestLogger(req: Request, res: Response, next: NextFunction) {
  const incoming = req.headers['x-request-id'];
  const id = typeof incoming === 'string' && SAFE_ID.test(incoming) ? incoming : randomUUID();
  req.headers['x-request-id'] = id;
  res.setHeader('X-Request-Id', id);
  const started = process.hrtime.bigint();
  res.on('finish', () => {
    if (process.env.ACCESS_LOG === 'false') return;
    const route = (req.route?.path as string | undefined) ?? '(unmatched)';
    const ms = Number((process.hrtime.bigint() - started) / 1_000_000n);
    const user = (req as Request & { user?: { userId?: string } }).user?.userId?.slice(0, 8) ?? '-';
    logger.log(`${req.method} ${req.baseUrl ?? ''}${route} ${res.statusCode} ${ms}ms rid=${id} user=${user}`);
  });
  next();
}
