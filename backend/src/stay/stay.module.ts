import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { GuestLookupController } from './guest-lookup.controller.js';
import { GuestLookupService } from './guest-lookup.service.js';
import { StayGuestController } from './stay-guest.controller.js';
import { StayGuestService } from './stay-guest.service.js';

/** Khai lưu trú: mới có phần lưu hồ sơ khách và tra khách cũ. Chưa gửi đi đâu. */
@Module({
  imports: [AuditModule],
  controllers: [StayGuestController, GuestLookupController],
  providers: [StayGuestService, GuestLookupService],
})
export class StayModule {}
