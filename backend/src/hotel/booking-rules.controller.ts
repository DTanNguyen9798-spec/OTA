import { Body, Controller, Get, Patch } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type UpdateBookingRules,
  updateBookingRulesSchema,
} from './booking-rules.schemas.js';
import { BookingRulesService } from './booking-rules.service.js';

/** Quy tắc nhận khách đặt trên app của khách sạn người đăng nhập. */
@Controller('hotel/booking-rules')
export class BookingRulesController {
  constructor(private readonly rules: BookingRulesService) {}

  @Get()
  @Can(StaffPolicy, 'viewBookingRules')
  get(@CurrentUser() user: StaffUser) {
    return this.rules.get(user);
  }

  @Patch()
  @Can(StaffPolicy, 'manageBookingRules')
  update(
    @CurrentUser() user: StaffUser,
    @Body({ schema: updateBookingRulesSchema }) body: UpdateBookingRules,
  ) {
    return this.rules.update(user, body);
  }
}
