import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { AlertContactController } from './alert-contact.controller.js';
import { AlertContactService } from './alert-contact.service.js';
import { AlertCoreModule } from './alert-core.module.js';

@Module({
  imports: [AuditModule, AlertCoreModule],
  controllers: [AlertContactController],
  providers: [AlertContactService],
})
export class AlertModule {}
