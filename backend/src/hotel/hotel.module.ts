import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { BookingRulesController } from './booking-rules.controller.js';
import { BookingRulesService } from './booking-rules.service.js';

/** Cài đặt của khách sạn do nhân viên sửa. */
@Module({
  imports: [AuditModule],
  controllers: [BookingRulesController],
  providers: [BookingRulesService],
})
export class HotelModule {}
