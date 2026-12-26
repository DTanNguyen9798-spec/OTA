import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { WsAdapter } from '@nestjs/platform-ws';
import { ObserveInstrument } from './app.module.js';
import { HTTP_OPTIONS } from './http-options.js';
import { ServerModule } from './server.module.js';
import { applyTrustProxy } from './trust-proxy.config.js';

async function bootstrap() {
  const app = await NestFactory.create<NestExpressApplication>(ServerModule, {
    ...HTTP_OPTIONS,
    instrument: ObserveInstrument,
  });
  // Sau reverse proxy: lấy IP khách từ X-Forwarded-For cho giới hạn tần suất. Mặc định tắt.
  applyTrustProxy(app);
  app.useWebSocketAdapter(new WsAdapter(app));
  // Khi deploy lại: gửi nốt sự kiện outbox đang dở rồi mới đóng kết nối database.
  app.enableShutdownHooks();
  await app.listen(process.env.PORT ?? 3000);
}
await bootstrap();
