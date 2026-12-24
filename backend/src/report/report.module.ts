import { Module } from '@nestjs/common';
import { DailyReportService } from './daily-report.service.js';
import { ReportController } from './report.controller.js';

/** Báo cáo vận hành, chỉ đọc. */
@Module({
  controllers: [ReportController],
  providers: [DailyReportService],
})
export class ReportModule {}
