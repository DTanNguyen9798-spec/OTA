import { Module } from '@nestjs/common';
import { PlatformModule } from '../platform/platform.module.js';
import { PlatformChannelRoomMapController } from './channel-room-map.controller.js';
import { ChannelRoomMapService } from './channel-room-map.service.js';
import { PlatformChannelSenderController } from './channel-sender.controller.js';
import { ChannelSenderService } from './channel-sender.service.js';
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
 * Map hạng phòng theo kênh (`channel_room_map`): quản trị hệ thống khai.
 * Địa chỉ email kênh dùng để gửi booking (`channel_senders`): quản trị hệ thống khai.
 */
@Module({
  imports: [PlatformModule],
  controllers: [
    PlatformChannelController,
    PlatformChannelTermsController,
    PlatformChannelRoomMapController,
    PlatformChannelSenderController,
    DeskChannelController,
  ],
  providers: [
    ChannelService,
    ChannelTermsService,
    ChannelRoomMapService,
    ChannelSenderService,
  ],
})
export class ChannelModule {}
