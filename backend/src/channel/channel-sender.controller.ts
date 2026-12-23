import {
  Body,
  Controller,
  Get,
  Header,
  Param,
  Patch,
  Post,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { idSchema } from '../staff/staff.schemas.js';
import {
  type CreateChannelSender,
  createChannelSenderSchema,
  type UpdateChannelSender,
  updateChannelSenderSchema,
} from './channel-sender.schemas.js';
import { ChannelSenderService } from './channel-sender.service.js';

/**
 * Địa chỉ email mà kênh dùng để gửi booking: chỉ quản trị toàn hệ thống, cùng quyền với sửa
 * kênh vì khai theo kênh, không theo khách sạn. Không có xoá. Token nhân viên khách sạn, kể
 * cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/channel-senders')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageChannels')
export class PlatformChannelSenderController {
  constructor(private readonly senders: ChannelSenderService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list() {
    return this.senders.list();
  }

  /** Địa chỉ đã khai cho kênh đó, kể cả đang tắt, thì 409 `sender_taken`. */
  @Post()
  create(
    @CurrentUser() admin: PlatformAdmin,
    @Body({ schema: createChannelSenderSchema }) body: CreateChannelSender,
  ) {
    return this.senders.create(admin, body);
  }

  @Patch(':id')
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateChannelSenderSchema }) body: UpdateChannelSender,
  ) {
    return this.senders.update(admin, id, body);
  }
}
