import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { CryptoModule } from '../crypto/crypto.module.js';
import { AlertContactController } from './alert-contact.controller.js';
import { AlertContactService } from './alert-contact.service.js';

@Module({
  imports: [AuditModule, CryptoModule],
  controllers: [AlertContactController],
  providers: [AlertContactService],
})
export class AlertModule {}
