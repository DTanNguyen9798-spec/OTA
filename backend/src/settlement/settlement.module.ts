import { Module } from '@nestjs/common';
import { ChannelReportService } from './channel-report.service.js';
import { G2jSettlementService } from './g2j-settlement.service.js';
import { SettlementController } from './settlement.controller.js';

/** Báo cáo đối soát kênh, chỉ đọc. Chưa có chốt kỳ (`settlements`, `settlement_lines`). */
@Module({
  controllers: [SettlementController],
  providers: [ChannelReportService, G2jSettlementService],
})
export class SettlementModule {}
