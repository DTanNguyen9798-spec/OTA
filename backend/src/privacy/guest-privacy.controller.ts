import { Body, Controller, Get, Patch } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type UpdateGuestPrivacy,
  updateGuestPrivacySchema,
} from './guest-privacy.js';
import { GuestPrivacyService } from './guest-privacy.service.js';

/** Nút ẩn danh thông tin khách của khách sạn người đăng nhập. */
@Controller('hotel/guest-privacy')
export class HotelGuestPrivacyController {
  constructor(private readonly privacy: GuestPrivacyService) {}

  @Get()
  @Can(StaffPolicy, 'viewGuestPrivacy')
  get(@CurrentUser() user: StaffUser) {
    return this.privacy.getHotel(user);
  }

  @Patch()
  @Can(StaffPolicy, 'manageGuestPrivacy')
  update(
    @CurrentUser() user: StaffUser,
    @Body({ schema: updateGuestPrivacySchema }) body: UpdateGuestPrivacy,
  ) {
    return this.privacy.updateHotel(user, body.anonymous);
  }
}

/**
 * Nút ẩn danh của quản trị app Khách: chỉ quản trị toàn hệ thống. Token nhân viên khách
 * sạn, kể cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/guest-privacy')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageGuestAppPrivacy')
export class PlatformGuestPrivacyController {
  constructor(private readonly privacy: GuestPrivacyService) {}

  @Get()
  get() {
    return this.privacy.getGuestApp();
  }

  @Patch()
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Body({ schema: updateGuestPrivacySchema }) body: UpdateGuestPrivacy,
  ) {
    return this.privacy.updateGuestApp(admin, body.anonymous);
  }
}
