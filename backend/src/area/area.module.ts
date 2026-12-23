import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import {
  AreaController,
  HotelAreaController,
  PlatformAreaController,
} from './area.controller.js';
import { AreaService } from './area.service.js';
import { PlatformHotelLocationController } from './hotel-location.controller.js';
import { HotelLocationService } from './hotel-location.service.js';

/** Quản trị khu vực và toạ độ khách sạn để khách chọn trên app Khách. */
@Module({
  imports: [AuditModule, PlatformModule],
  controllers: [
    AreaController,
    HotelAreaController,
    PlatformAreaController,
    PlatformHotelLocationController,
  ],
  providers: [AreaService, HotelLocationService],
})
export class AreaModule {}
