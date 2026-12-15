import { Module } from '@nestjs/common';
import { PlatformModule } from '../platform/platform.module.js';
import { PlatformChannelController } from './channel.controller.js';
import { ChannelService } from './channel.service.js';

/** Quản trị kênh bán (bảng `channels`) từ web quản trị hệ thống. */
@Module({
  imports: [PlatformModule],
  controllers: [PlatformChannelController],
  providers: [ChannelService],
})
export class ChannelModule {}
