import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { AckStatsController } from './ack-stats.controller.js';
import { AckStatsService } from './ack-stats.service.js';
import { AlertContactController } from './alert-contact.controller.js';
import { AlertContactService } from './alert-contact.service.js';
import { AlertSettingsController } from './alert-settings.controller.js';
import { AlertSettingsService } from './alert-settings.service.js';
import { AlertCoreModule } from './alert-core.module.js';

@Module({
  imports: [AuditModule, AlertCoreModule],
  controllers: [
    AlertContactController,
    AlertSettingsController,
    AckStatsController,
  ],
  providers: [AlertContactService, AlertSettingsService, AckStatsService],
})
export class AlertModule {}
