import {
  Body,
  Controller,
  Delete,
  Get,
  Header,
  Headers,
  HttpCode,
  Param,
  Post,
  UseGuards,
} from '@nestjs/common';
import { Public } from '@nestjs/authentication';
import { Throttle, ThrottlerGuard } from '@nestjs/throttler';
import { idSchema } from '../staff/staff.schemas.js';
import { DeviceHash } from './device-key.js';
import {
  type GuestConfirm,
  guestConfirmSchema,
  type GuestHold,
  guestHoldSchema,
} from './guest.schemas.js';
import { GuestBookingService } from './guest-booking.service.js';
import { readProof, VERIFICATION_HEADER } from './guest-verification.js';

/**
 * Một địa chỉ mạng được gọi bao nhiêu lần mỗi phút, đếm riêng từng route. Để rộng vì nhiều
 * khách dùng 4G chung một IP (CGNAT). App không hỏi định kỳ: danh sách tải lại khi mở tab,
 * mở lại app và sau mỗi lần xác nhận hoặc huỷ.
 */
export const GUEST_ACTION_LIMIT_PER_MINUTE = 120;
export const GUEST_LIST_LIMIT_PER_MINUTE = 300;

const ACTION_LIMIT = {
  default: { limit: GUEST_ACTION_LIMIT_PER_MINUTE, ttl: 60_000 },
};
const LIST_LIMIT = {
  default: { limit: GUEST_LIST_LIMIT_PER_MINUTE, ttl: 60_000 },
};

/**
 * API của app Khách. Không đăng nhập: mọi route là @Public() và PHẢI lấy @DeviceHash(),
 * chỉ đụng tới đơn của đúng mã đó.
 * Guard chạy trước khi đọc mã máy nên lần gọi sai mã cũng bị đếm.
 */
@Controller('public')
@Public()
@UseGuards(ThrottlerGuard)
export class GuestBookingController {
  constructor(private readonly guests: GuestBookingService) {}

  /** Không đặt @Throttle: theo mức mặc định của THROTTLER_OPTIONS, 20 lần mỗi phút. */
  @Post('holds')
  @Header('Cache-Control', 'no-store')
  hold(
    @DeviceHash() device: Buffer,
    @Body({ schema: guestHoldSchema }) body: GuestHold,
    @Headers(VERIFICATION_HEADER) proof?: unknown,
  ) {
    return this.guests.hold(device, body, readProof(proof));
  }

  @Delete('holds/:id')
  @Throttle(ACTION_LIMIT)
  @HttpCode(204)
  async release(
    @DeviceHash() device: Buffer,
    @Param('id', { schema: idSchema }) id: string,
  ): Promise<void> {
    await this.guests.release(device, id);
  }

  @Post('holds/:id/confirm')
  @Throttle(ACTION_LIMIT)
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  confirm(
    @DeviceHash() device: Buffer,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: guestConfirmSchema }) body: GuestConfirm,
  ) {
    return this.guests.confirm(device, id, body.nickname);
  }

  @Get('bookings')
  @Throttle(LIST_LIMIT)
  @Header('Cache-Control', 'no-store')
  list(@DeviceHash() device: Buffer) {
    return this.guests.list(device);
  }

  @Post('bookings/:id/cancel')
  @Throttle(ACTION_LIMIT)
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  cancel(
    @DeviceHash() device: Buffer,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.guests.cancel(device, id);
  }
}
