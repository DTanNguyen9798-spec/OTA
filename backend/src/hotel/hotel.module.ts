import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { BookingRulesController } from './booking-rules.controller.js';
import { BookingRulesService } from './booking-rules.service.js';
import { CleaningController } from './cleaning.controller.js';
import { CleaningService } from './cleaning.service.js';
import { NonRefundableChannelsController } from './non-refundable-channels.controller.js';
import { NonRefundableChannelsService } from './non-refundable-channels.service.js';
import { RoomRatesController } from './room-rates.controller.js';
import { RoomRatesService } from './room-rates.service.js';
import { RoomsController } from './rooms.controller.js';
import { RoomsService } from './rooms.service.js';

/** Cài đặt của khách sạn do nhân viên sửa. */
@Module({
  imports: [AuditModule],
  controllers: [
    BookingRulesController,
    CleaningController,
    NonRefundableChannelsController,
    RoomRatesController,
    RoomsController,
  ],
  providers: [
    BookingRulesService,
    CleaningService,
    NonRefundableChannelsService,
    RoomRatesService,
    RoomsService,
  ],
})
export class HotelModule {}
