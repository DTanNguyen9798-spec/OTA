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
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CreateChannelTerms,
  createChannelTermsSchema,
  hotelCodeParamSchema,
} from './channel-terms.schemas.js';
import { ChannelTermsService } from './channel-terms.service.js';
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

/**
 * Điều khoản kênh của từng khách sạn: chỉ quản trị toàn hệ thống. Chỉ xem và thêm dòng
 * hiệu lực từ ngày mai; không có sửa, xoá (booking đã ra giữ nguyên số tiền).
 */
@Controller('platform/hotels/:hotelCode/channel-terms')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageChannelTerms')
export class PlatformChannelTermsController {
  constructor(private readonly terms: ChannelTermsService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
  ) {
    return this.terms.list(hotelCode);
  }

  @Post()
  create(
    @CurrentUser() admin: PlatformAdmin,
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
    @Body({ schema: createChannelTermsSchema }) body: CreateChannelTerms,
  ) {
    return this.terms.create(admin, hotelCode, body);
  }
}

/**
 * Kênh đang bật cho app lễ tân (chọn kênh, biết kênh nào có mã đơn). Chỉ đọc.
 * Cùng quyền với tạo booking: lễ tân, quản lý, chủ. Kế toán không cần.
 */
@Controller('channels')
@Can(StaffPolicy, 'operateBookings')
export class DeskChannelController {
  constructor(private readonly channels: ChannelService) {}

  @Get()
  // Tắt/bật kênh phải tới quầy ở lần tải sau, không nằm lại trong cache.
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.channels.listActive(user.hotelId);
  }
}
