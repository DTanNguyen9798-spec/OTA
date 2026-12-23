import {
  Body,
  Controller,
  Delete,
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
  type CreateChannelRoomMap,
  createChannelRoomMapSchema,
  type UpdateChannelRoomMap,
  updateChannelRoomMapSchema,
} from './channel-room-map.schemas.js';
import { ChannelRoomMapService } from './channel-room-map.service.js';
import { hotelCodeParamSchema } from './channel-terms.schemas.js';

/**
 * Map tên hạng phòng trong email của kênh sang hạng phòng của khách sạn: chỉ quản trị toàn
 * hệ thống. Token nhân viên khách sạn, kể cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/hotels/:hotelCode/channel-room-map')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageChannelRoomMap')
export class PlatformChannelRoomMapController {
  constructor(private readonly maps: ChannelRoomMapService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
  ) {
    return this.maps.list(hotelCode);
  }

  /** Tên đã khai cho kênh đó thì 409 `room_name_taken`. */
  @Post()
  create(
    @CurrentUser() admin: PlatformAdmin,
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
    @Body({ schema: createChannelRoomMapSchema }) body: CreateChannelRoomMap,
  ) {
    return this.maps.create(admin, hotelCode, body);
  }

  @Patch(':id')
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateChannelRoomMapSchema }) body: UpdateChannelRoomMap,
  ) {
    return this.maps.update(admin, hotelCode, id, body);
  }

  @Delete(':id')
  remove(
    @CurrentUser() admin: PlatformAdmin,
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.maps.remove(admin, hotelCode, id);
  }
}
