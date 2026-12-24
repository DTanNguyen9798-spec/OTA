import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type DailyReportQuery,
  dailyReportQuerySchema,
} from './daily-report.js';
import { DailyReportService } from './daily-report.service.js';

@Controller('reports')
export class ReportController {
  constructor(private readonly daily: DailyReportService) {}

  /** `?date=YYYY-MM-DD`: một ngày lịch theo giờ khách sạn, không nhận ngày tương lai. */
  @Get('daily')
  @Can(StaffPolicy, 'viewSettlements')
  dailyReport(
    @CurrentUser() user: StaffUser,
    @Query({ schema: dailyReportQuerySchema }) query: DailyReportQuery,
  ) {
    return this.daily.report(user, query);
  }
}
