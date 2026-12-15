import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { AreaController, HotelAreaController } from './area.controller.js';
import { AreaService } from './area.service.js';

/** Quản trị khu vực để khách chọn trên app Khách. */
@Module({
  imports: [AuditModule],
  controllers: [AreaController, HotelAreaController],
  providers: [AreaService],
})
export class AreaModule {}
