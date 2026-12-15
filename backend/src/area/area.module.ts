import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import {
  AreaController,
  HotelAreaController,
  PlatformAreaController,
} from './area.controller.js';
import { AreaService } from './area.service.js';

/** Quản trị khu vực để khách chọn trên app Khách. */
@Module({
  imports: [AuditModule, PlatformModule],
  controllers: [AreaController, HotelAreaController, PlatformAreaController],
  providers: [AreaService],
})
export class AreaModule {}
