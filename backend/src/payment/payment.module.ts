import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PaymentController } from './payment.controller.js';
import { PaymentService } from './payment.service.js';

/** Giá thật và khoản khách sạn thu tại quầy. Chưa có duyệt chuyển khoản. */
@Module({
  imports: [AuditModule],
  controllers: [PaymentController],
  providers: [PaymentService],
})
export class PaymentModule {}
