import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PaymentReviewController } from './payment-review.controller.js';
import { PaymentReviewService } from './payment-review.service.js';
import { PaymentController } from './payment.controller.js';
import { PaymentService } from './payment.service.js';

/** Giá thật, khoản khách sạn thu tại quầy và hàng chờ duyệt chuyển khoản. */
@Module({
  imports: [AuditModule],
  controllers: [PaymentController, PaymentReviewController],
  providers: [PaymentService, PaymentReviewService],
})
export class PaymentModule {}
