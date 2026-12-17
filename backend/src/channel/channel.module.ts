import { Module } from '@nestjs/common';
import { PlatformModule } from '../platform/platform.module.js';
import { ChannelTermsService } from './channel-terms.service.js';
import {
  DeskChannelController,
  PlatformChannelController,
  PlatformChannelTermsController,
} from './channel.controller.js';
import { ChannelService } from './channel.service.js';

/**
 * Kênh bán (bảng `channels`): quản trị hệ thống sửa, quầy lễ tân đọc kênh đang bật.
 * Điều khoản kênh (`channel_terms`): quản trị hệ thống xem và thêm.
 */
@Module({
  imports: [PlatformModule],
  controllers: [
    PlatformChannelController,
    PlatformChannelTermsController,
    DeskChannelController,
  ],
  providers: [ChannelService, ChannelTermsService],
})
export class ChannelModule {}
