import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Post,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type AvailabilityQuery,
  availabilityQuerySchema,
  type Hold,
  holdSchema,
  type MoveGuest,
  moveGuestSchema,
} from './booking.schemas.js';
import { type BookingActor, BookingService } from './booking.service.js';

const actorOf = (user: StaffUser): BookingActor => ({
  hotelId: user.hotelId,
  staffId: user.id,
});

@Controller('bookings')
@Can(StaffPolicy, 'operateBookings')
export class BookingController {
  constructor(private readonly bookings: BookingService) {}

  @Get('availability')
  availability(
    @CurrentUser() user: StaffUser,
    @Query({ schema: availabilityQuerySchema }) query: AvailabilityQuery,
  ) {
    return this.bookings.findAvailability(
      user.hotelId,
      query.startsAt,
      query.endsAt,
    );
  }

  @Post()
  hold(
    @CurrentUser() user: StaffUser,
    @Body({ schema: holdSchema }) body: Hold,
  ) {
    return this.bookings.hold(actorOf(user), body);
  }

  @Post(':id/confirm')
  @HttpCode(200)
  confirm(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.bookings.confirm(actorOf(user), id);
  }

  @Post(':id/cancel')
  @HttpCode(200)
  cancel(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.bookings.cancel(actorOf(user), id);
  }
}

/** `id` là lượt ở (booking_rooms), không phải booking: một booking có thể có nhiều phòng. */
@Controller('booking-rooms')
@Can(StaffPolicy, 'operateBookings')
export class BookingRoomController {
  constructor(private readonly bookings: BookingService) {}

  @Post(':id/move')
  @HttpCode(200)
  move(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: moveGuestSchema }) body: MoveGuest,
  ) {
    return this.bookings.moveGuest(actorOf(user), id, body.roomId);
  }
}
