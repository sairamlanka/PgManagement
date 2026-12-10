import { ArgumentsHost, Catch, ExceptionFilter, HttpException, HttpStatus, Logger } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomUUID } from 'crypto';

/** One error shape for every response: { code, message, requestId }. Never leaks stack traces. */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger('Errors');

  catch(exception: unknown, host: ArgumentsHost) {
    const res = host.switchToHttp().getResponse();
    const req = host.switchToHttp().getRequest();
    const requestId: string = req.headers['x-request-id'] ?? randomUUID();
    let status = HttpStatus.INTERNAL_SERVER_ERROR;
    let code = 'INTERNAL_ERROR';
    let message: string | string[] = 'Something went wrong';

    if (exception instanceof HttpException) {
      status = exception.getStatus();
      const body = exception.getResponse() as string | { message?: string | string[]; code?: string };
      if (typeof body === 'string') message = body;
      else {
        message = body.message ?? exception.message;
        code = body.code ?? HttpStatus[status] ?? code;
      }
      if (code === 'INTERNAL_ERROR') code = HttpStatus[status] ?? code;
    } else if (exception instanceof Prisma.PrismaClientKnownRequestError && exception.code === 'P2002') {
      status = HttpStatus.CONFLICT;
      code = 'CONFLICT';
      message = 'A record with these details already exists';
    } else {
      this.logger.error(`[${requestId}] ${(exception as Error)?.name}: ${(exception as Error)?.message}`);
    }
    res.status(status).json({ code, message, requestId });
  }
}
