import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import { BookingModule } from './booking.module.js';
import { GuestCatalogController } from './guest-catalog.controller.js';
import { GuestCatalogService } from './guest-catalog.service.js';
import { PlatformGuestNoShowController } from './guest-no-show-reset.controller.js';
import { GuestNoShowResetService } from './guest-no-show-reset.js';
import { GuestBookingController } from './guest.controller.js';
import { GuestBookingService } from './guest-booking.service.js';

/**
 * API của app Khách. Tách khỏi BookingModule vì cần giới hạn tần suất (ThrottlerModule,
 * cấu hình toàn cục trong StaffModule). Kèm route quản trị hệ thống mở khoá tay máy bị
 * chặn vì không đến.
 */
@Module({
  imports: [AuditModule, BookingModule, PlatformModule],
  controllers: [
    GuestCatalogController,
    GuestBookingController,
    PlatformGuestNoShowController,
  ],
  providers: [GuestBookingService, GuestCatalogService, GuestNoShowResetService],
})
export class GuestModule {}
