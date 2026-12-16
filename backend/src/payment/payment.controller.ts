import { Body, Controller, Get, Param, Post, Put } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { idSchema } from '../staff/staff.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CorrectPayment,
  correctPaymentSchema,
  type RecordPayment,
  recordPaymentSchema,
  type SetPrice,
  setPriceSchema,
} from './payment.js';
import { PaymentService } from './payment.service.js';

/** Giá thật và khoản thu của một booking thuộc khách sạn người đăng nhập. */
@Controller('bookings/:id')
export class PaymentController {
  constructor(private readonly payments: PaymentService) {}

  @Get('payments')
  @Can(StaffPolicy, 'viewPayments')
  list(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.payments.list(user, id);
  }

  @Put('price')
  @Can(StaffPolicy, 'recordPayments')
  setPrice(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: setPriceSchema }) body: SetPrice,
  ) {
    return this.payments.setPrice(user, id, body);
  }

  @Post('payments')
  @Can(StaffPolicy, 'recordPayments')
  record(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: recordPaymentSchema }) body: RecordPayment,
  ) {
    return this.payments.record(user, id, body);
  }

  @Post('payments/corrections')
  @Can(StaffPolicy, 'recordPayments')
  correct(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: correctPaymentSchema }) body: CorrectPayment,
  ) {
    return this.payments.correct(user, id, body);
  }
}
