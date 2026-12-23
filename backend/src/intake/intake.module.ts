import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { PlatformModule } from '../platform/platform.module.js';
import {
  InboundEmailController,
  PlatformInboundEmailController,
} from './inbound-email.controller.js';
import { InboundEmailService } from './inbound-email.service.js';
import {
  INTAKE_ACCOUNT,
  INTAKE_MISCONFIGURED,
  type IntakeAccount,
  readIntakeAccount,
} from './intake.config.js';
import { MailboxStatusService } from './mailbox-status.service.js';

/** API hàng thư "Cần xem tay". Đọc hộp thư nằm ở `IntakeWorkerModule`. */
@Module({
  imports: [AuditModule, PlatformModule],
  controllers: [InboundEmailController, PlatformInboundEmailController],
  providers: [
    InboundEmailService,
    MailboxStatusService,
    {
      // Cấu hình sai thì IntakeWorkerModule đã báo log.
      provide: INTAKE_ACCOUNT,
      useFactory: (): IntakeAccount | null => readIntakeAccount().account,
    },
    {
      provide: INTAKE_MISCONFIGURED,
      useFactory: (): boolean => readIntakeAccount().problem !== undefined,
    },
  ],
})
export class IntakeModule {}
