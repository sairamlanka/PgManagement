import { INestApplication, ValidationPipe } from '@nestjs/common';
import helmet from 'helmet';
import { NestExpressApplication } from '@nestjs/platform-express';
import { requestLogger } from './common/request-logger';

/** Shared app setup used by main.ts and the e2e tests. */
export function configureApp(app: INestApplication) {
  app.setGlobalPrefix('api/v1');
  // Behind one load balancer: use its X-Forwarded-For so rate limits apply per client, not per proxy.
  (app as NestExpressApplication).set('trust proxy', 1);
  app.use(requestLogger);
  app.use(helmet());
  app.enableCors({ origin: false });
  app.useGlobalPipes(
    new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true }),
  );
  return app;
}

// Money is BigInt (paise) in the database; serialise it as a JSON number (safe below 2^53 paise).
(BigInt.prototype as unknown as { toJSON: () => number }).toJSON = function (this: bigint) {
  return Number(this);
};
