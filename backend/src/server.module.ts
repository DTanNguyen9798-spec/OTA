import { Module } from '@nestjs/common';
import { AppModule } from './app.module.js';
import { NotificationModule } from './notification/notification.module.js';

/**
 * Module gốc của máy chủ. Lệnh chạy tay (`staff:owner`) dùng AppModule: nếu nạp cả
 * NotificationModule, nó sẽ rút mất sự kiện đơn mà không có quầy nào đang nối để nhận.
 */
@Module({ imports: [AppModule, NotificationModule] })
export class ServerModule {}
