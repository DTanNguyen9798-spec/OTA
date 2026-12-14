import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { BookingModule } from './booking.module.js';
import { GuestCatalogController } from './guest-catalog.controller.js';
import { GuestCatalogService } from './guest-catalog.service.js';
import { GuestBookingController } from './guest.controller.js';
import { GuestBookingService } from './guest-booking.service.js';

/**
 * API của app Khách. Tách khỏi BookingModule vì cần giới hạn tần suất (ThrottlerModule,
 * cấu hình toàn cục trong StaffModule).
 */
@Module({
  imports: [AuditModule, BookingModule],
  controllers: [GuestCatalogController, GuestBookingController],
  providers: [GuestBookingService, GuestCatalogService],
})
export class GuestModule {}
