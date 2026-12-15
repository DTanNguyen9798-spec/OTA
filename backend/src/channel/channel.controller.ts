import { Body, Controller, Get, Param, Patch, Post } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import {
  channelCodeParamSchema,
  type CreateChannel,
  createChannelSchema,
  type UpdateChannel,
  updateChannelSchema,
} from './channel.schemas.js';
import { ChannelService } from './channel.service.js';

/**
 * Thêm, đổi tên, bật/tắt kênh bán: chỉ quản trị toàn hệ thống. Không có xoá.
 * Token nhân viên khách sạn, kể cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/channels')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageChannels')
export class PlatformChannelController {
  constructor(private readonly channels: ChannelService) {}

  @Get()
  list() {
    return this.channels.list();
  }

  @Post()
  create(
    @CurrentUser() admin: PlatformAdmin,
    @Body({ schema: createChannelSchema }) body: CreateChannel,
  ) {
    return this.channels.create(admin, body);
  }

  @Patch(':code')
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Param('code', { schema: channelCodeParamSchema }) code: string,
    @Body({ schema: updateChannelSchema }) body: UpdateChannel,
  ) {
    return this.channels.update(admin, code, body);
  }
}
