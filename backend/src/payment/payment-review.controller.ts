import { Body, Controller, Get, Post, Query } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type ApprovePayments,
  approvePaymentsSchema,
  type ReviewQueueQuery,
  reviewQueueSchema,
} from './payment-review.js';
import { PaymentReviewService } from './payment-review.service.js';

/**
 * Hàng chờ duyệt chuyển khoản của khách sạn người đăng nhập. Xem và duyệt đều cần
 * `approve_payments` (Chủ, hoặc người Chủ cấp); service đọc lại quyền khi duyệt.
 */
@Controller('payment-reviews')
export class PaymentReviewController {
  constructor(private readonly reviews: PaymentReviewService) {}

  @Get()
  @Can(StaffPolicy, 'approvePayments')
  queue(
    @CurrentUser() user: StaffUser,
    @Query({ schema: reviewQueueSchema }) query: ReviewQueueQuery,
  ) {
    return this.reviews.queue(user, query);
  }

  @Post()
  @Can(StaffPolicy, 'approvePayments')
  approve(
    @CurrentUser() user: StaffUser,
    @Body({ schema: approvePaymentsSchema }) body: ApprovePayments,
  ) {
    return this.reviews.approve(user, body);
  }
}
