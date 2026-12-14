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
import { ThrottlerGuard } from '@nestjs/throttler';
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
 * API của app Khách. Không đăng nhập: mọi route là @Public() và PHẢI lấy @DeviceHash(),
 * chỉ đụng tới đơn của đúng mã đó.
 */
@Controller('public')
@Public()
export class GuestBookingController {
  constructor(private readonly guests: GuestBookingService) {}

  /** Giới hạn theo IP (mặc định trong StaffModule: 20 lần mỗi phút). */
  @Post('holds')
  @UseGuards(ThrottlerGuard)
  @Header('Cache-Control', 'no-store')
  hold(
    @DeviceHash() device: Buffer,
    @Body({ schema: guestHoldSchema }) body: GuestHold,
    @Headers(VERIFICATION_HEADER) proof?: unknown,
  ) {
    return this.guests.hold(device, body, readProof(proof));
  }

  @Delete('holds/:id')
  @HttpCode(204)
  async release(
    @DeviceHash() device: Buffer,
    @Param('id', { schema: idSchema }) id: string,
  ): Promise<void> {
    await this.guests.release(device, id);
  }

  @Post('holds/:id/confirm')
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
  @Header('Cache-Control', 'no-store')
  list(@DeviceHash() device: Buffer) {
    return this.guests.list(device);
  }

  @Post('bookings/:id/cancel')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  cancel(
    @DeviceHash() device: Buffer,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.guests.cancel(device, id);
  }
}
