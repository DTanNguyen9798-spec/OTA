import { Module } from '@nestjs/common';
import { PlatformModule } from '../platform/platform.module.js';
import {
  DeskChannelController,
  PlatformChannelController,
} from './channel.controller.js';
import { ChannelService } from './channel.service.js';

/** Kênh bán (bảng `channels`): quản trị hệ thống sửa, quầy lễ tân đọc kênh đang bật. */
@Module({
  imports: [PlatformModule],
  controllers: [PlatformChannelController, DeskChannelController],
  providers: [ChannelService],
})
export class ChannelModule {}
