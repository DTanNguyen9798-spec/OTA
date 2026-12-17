import { Body, Controller, HttpCode, Post, UseGuards } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { Throttle, ThrottlerGuard } from '@nestjs/throttler';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type GuestLookupInput,
  guestLookupSchema,
} from './guest-lookup.schemas.js';
import { GuestLookupService } from './guest-lookup.service.js';

/** Số lần tra mỗi phút từ một địa chỉ: đủ cho quầy, chặn dò hàng loạt. */
export const LOOKUP_LIMIT_PER_MINUTE = 30;

/**
 * Tra khách cũ ở quầy. POST để giấy tờ, điện thoại đi trong body, không nằm trên URL
 * (log truy cập, lịch sử trình duyệt). Không ghi gì ngoài nhật ký tra.
 */
@Controller('guest-lookup')
@Can(StaffPolicy, 'lookupPastGuests')
@UseGuards(ThrottlerGuard)
@Throttle({ default: { limit: LOOKUP_LIMIT_PER_MINUTE, ttl: 60_000 } })
export class GuestLookupController {
  constructor(private readonly lookup: GuestLookupService) {}

  @Post()
  @HttpCode(200)
  search(
    @CurrentUser() user: StaffUser,
    @Body({ schema: guestLookupSchema }) body: GuestLookupInput,
  ) {
    return this.lookup.search(user, body.query);
  }
}
