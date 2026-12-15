import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import {
  HotelGuestPrivacyController,
  PlatformGuestPrivacyController,
} from './guest-privacy.controller.js';
import { GuestPrivacyService } from './guest-privacy.service.js';

/** Hai nút ẩn danh thông tin khách: của khách sạn và của quản trị app Khách. */
@Module({
  imports: [AuditModule, PlatformModule],
  controllers: [HotelGuestPrivacyController, PlatformGuestPrivacyController],
  providers: [GuestPrivacyService],
})
export class PrivacyModule {}
