import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type ChannelReportQuery,
  channelReportQuerySchema,
} from './channel-report.js';
import { ChannelReportService } from './channel-report.service.js';
import {
  type G2jSettlementQuery,
  g2jSettlementQuerySchema,
} from './g2j-settlement.js';
import { G2jSettlementService } from './g2j-settlement.service.js';

/** Báo cáo đối soát kênh của khách sạn người đăng nhập. Chỉ đọc. */
@Controller('settlements')
export class SettlementController {
  constructor(
    private readonly g2j: G2jSettlementService,
    private readonly channelReport: ChannelReportService,
  ) {}

  /** `?month=YYYY-MM&half=1|2`: kỳ 01–15 hoặc 16–cuối tháng, theo ngày check-out. */
  @Get('g2j')
  @Can(StaffPolicy, 'viewSettlements')
  g2jReport(
    @CurrentUser() user: StaffUser,
    @Query({ schema: g2jSettlementQuerySchema }) query: G2jSettlementQuery,
  ) {
    return this.g2j.report(user, query);
  }

  /** `?from=YYYY-MM-DD&to=YYYY-MM-DD`: tổng theo từng kênh, tối đa 366 ngày. */
  @Get('channels')
  @Can(StaffPolicy, 'viewSettlements')
  channels(
    @CurrentUser() user: StaffUser,
    @Query({ schema: channelReportQuerySchema }) query: ChannelReportQuery,
  ) {
    return this.channelReport.report(user, query);
  }
}
