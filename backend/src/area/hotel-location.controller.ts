import { Body, Controller, Get, Param, Put } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import {
  hotelCodeParamSchema,
  type HotelLocation,
  hotelLocationSchema,
} from './hotel-location.schemas.js';
import { HotelLocationService } from './hotel-location.service.js';

/** Danh sách khách sạn kèm toạ độ, địa chỉ, số điện thoại của từng khách sạn: chỉ quản trị toàn hệ thống. */
@Controller('platform/hotels')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageHotelLocations')
export class PlatformHotelLocationController {
  constructor(private readonly locations: HotelLocationService) {}

  @Get()
  list() {
    return this.locations.list();
  }

  @Put(':hotelCode/location')
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Param('hotelCode', { schema: hotelCodeParamSchema }) hotelCode: string,
    @Body({ schema: hotelLocationSchema }) body: HotelLocation,
  ) {
    return this.locations.update(admin, hotelCode, body);
  }
}
