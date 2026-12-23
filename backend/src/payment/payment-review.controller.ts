import { Body, Controller, Get, Post, Query, Res } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import type { Response } from 'express';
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

  /** Body giữ là mảng (app cũ đọc vậy), nên báo bị cắt bằng header `X-Truncated`. */
  @Get()
  @Can(StaffPolicy, 'approvePayments')
  async queue(
    @CurrentUser() user: StaffUser,
    @Query({ schema: reviewQueueSchema }) query: ReviewQueueQuery,
    @Res({ passthrough: true }) response: Response,
  ) {
    const { items, truncated } = await this.reviews.queue(user, query);
    if (truncated) response.setHeader('X-Truncated', 'true');
    return items;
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
