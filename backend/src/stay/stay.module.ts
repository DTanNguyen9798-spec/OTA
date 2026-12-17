import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { GuestLookupController } from './guest-lookup.controller.js';
import { GuestLookupService } from './guest-lookup.service.js';
import { StayDeclarationController } from './stay-declaration.controller.js';
import { StayDeclarationService } from './stay-declaration.service.js';
import { StayGuestController } from './stay-guest.controller.js';
import { StayGuestService } from './stay-guest.service.js';

/**
 * Khai lưu trú: lưu hồ sơ khách, tra khách cũ, quầy đánh dấu đã khai. Chưa gửi đi đâu.
 */
@Module({
  imports: [AuditModule],
  controllers: [
    StayGuestController,
    StayDeclarationController,
    GuestLookupController,
  ],
  providers: [StayGuestService, StayDeclarationService, GuestLookupService],
})
export class StayModule {}
