import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { BookingModule } from '../booking/booking.module.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import { BookingRulesController } from './booking-rules.controller.js';
import { BookingRulesService } from './booking-rules.service.js';
import {
  ChannelCloseAlertsController,
  ChannelThresholdsController,
} from './channel-thresholds.controller.js';
import { ChannelThresholdsService } from './channel-thresholds.service.js';
import { CleaningController } from './cleaning.controller.js';
import { CleaningService } from './cleaning.service.js';
import { NonRefundableChannelsController } from './non-refundable-channels.controller.js';
import { NonRefundableChannelsService } from './non-refundable-channels.service.js';
import { RateRulesController } from './rate-rules.controller.js';
import { RateRulesService } from './rate-rules.service.js';
import { RoomRatesController } from './room-rates.controller.js';
import { RoomRatesService } from './room-rates.service.js';
import { RoomSetupController } from './room-setup.controller.js';
import { RoomSetupService } from './room-setup.service.js';

/** Cài đặt của khách sạn do nhân viên sửa. */
@Module({
  imports: [AuditModule, BookingModule],
  controllers: [
    BookingRulesController,
    ChannelCloseAlertsController,
    ChannelThresholdsController,
    CleaningController,
    NonRefundableChannelsController,
    RateRulesController,
    RoomRatesController,
    RoomSetupController,
  ],
  providers: [
    BookingRulesService,
    ChannelThresholdsService,
    CleaningService,
    NonRefundableChannelsService,
    RateRulesService,
    RoomRatesService,
    RoomSetupService,
    StaffPolicy,
  ],
})
export class HotelModule {}
