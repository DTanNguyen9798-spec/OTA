import { NestFactory } from '@nestjs/core';
import { WsAdapter } from '@nestjs/platform-ws';
import { ObserveInstrument } from './app.module.js';
import { ServerModule } from './server.module.js';

async function bootstrap() {
  const app = await NestFactory.create(ServerModule, {
    instrument: ObserveInstrument,
  });
  app.useWebSocketAdapter(new WsAdapter(app));
  // Khi deploy lại: gửi nốt sự kiện outbox đang dở rồi mới đóng kết nối database.
  app.enableShutdownHooks();
  await app.listen(process.env.PORT ?? 3000);
}
await bootstrap();
