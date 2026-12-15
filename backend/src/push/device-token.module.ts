import { Module } from '@nestjs/common';
import { DeviceTokenController } from './device-token.controller.js';

/** API đăng ký máy nhận thông báo. Có trong AppModule nên chạy được cả khi chưa cấu hình FCM. */
@Module({ controllers: [DeviceTokenController] })
export class DeviceTokenModule {}
