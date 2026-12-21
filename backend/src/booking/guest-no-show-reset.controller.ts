import { Body, Controller, HttpCode, Post } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import {
  GuestNoShowResetService,
  type UnblockGuestDevice,
  unblockGuestDeviceSchema,
} from './guest-no-show-reset.js';

/**
 * Mở tay (xoá nợ) máy khách bị chặn giữ chỗ vì không đến. Chỉ quản trị toàn hệ thống;
 * token nhân viên khách sạn, kể cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/guest-devices')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'resetGuestNoShows')
export class PlatformGuestNoShowController {
  constructor(private readonly resets: GuestNoShowResetService) {}

  @Post('unblock')
  @HttpCode(200)
  unblock(
    @CurrentUser() admin: PlatformAdmin,
    @Body({ schema: unblockGuestDeviceSchema }) body: UnblockGuestDevice,
  ) {
    return this.resets.reset(admin, body);
  }
}
