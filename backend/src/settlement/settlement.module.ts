import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { ChannelReportService } from './channel-report.service.js';
import { G2jSettlementService } from './g2j-settlement.service.js';
import { SettlementLockService } from './settlement-lock.service.js';
import { SettlementController } from './settlement.controller.js';

/** Báo cáo đối soát kênh, và khoá kỳ (`settlement_locks`). */
@Module({
  imports: [AuditModule],
  controllers: [SettlementController],
  providers: [
    ChannelReportService,
    G2jSettlementService,
    SettlementLockService,
  ],
})
export class SettlementModule {}
