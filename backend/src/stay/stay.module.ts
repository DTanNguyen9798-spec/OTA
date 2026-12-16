import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { CryptoModule } from '../crypto/crypto.module.js';
import { StayGuestController } from './stay-guest.controller.js';
import { StayGuestService } from './stay-guest.service.js';

/** Khai lưu trú: mới có phần lưu hồ sơ khách. Chưa gửi đi đâu. */
@Module({
  imports: [AuditModule, CryptoModule],
  controllers: [StayGuestController],
  providers: [StayGuestService],
})
export class StayModule {}
