import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import {
  InboundEmailController,
  PlatformInboundEmailController,
} from './inbound-email.controller.js';
import { InboundEmailService } from './inbound-email.service.js';

/** API hàng thư "Cần xem tay". Đọc hộp thư nằm ở `IntakeWorkerModule`. */
@Module({
  imports: [AuditModule, PlatformModule],
  controllers: [InboundEmailController, PlatformInboundEmailController],
  providers: [InboundEmailService],
})
export class IntakeModule {}
