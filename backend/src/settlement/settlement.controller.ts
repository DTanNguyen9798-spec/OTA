import { Body, Controller, Get, HttpCode, Post, Query } from '@nestjs/common';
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
import {
  type LockPeriod,
  lockPeriodSchema,
  type LocksQuery,
  locksQuerySchema,
  type UnlockPeriod,
  unlockPeriodSchema,
} from './settlement-lock.js';
import { SettlementLockService } from './settlement-lock.service.js';

/** Đối soát kênh của khách sạn người đăng nhập: báo cáo (chỉ đọc) và khoá kỳ. */
@Controller('settlements')
export class SettlementController {
  constructor(
    private readonly g2j: G2jSettlementService,
    private readonly channelReport: ChannelReportService,
    private readonly locks: SettlementLockService,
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

  /** `?month=YYYY-MM`: các kỳ của từng kênh trong tháng, kỳ nào đã khoá. */
  @Get('locks')
  @Can(StaffPolicy, 'viewSettlements')
  periods(
    @CurrentUser() user: StaffUser,
    @Query({ schema: locksQuerySchema }) query: LocksQuery,
  ) {
    return this.locks.list(user, query.month);
  }

  /** Khoá một kỳ đã qua của một kênh. Gửi lại kỳ đang khoá thì không đổi gì. */
  @Post('locks')
  @HttpCode(200)
  @Can(StaffPolicy, 'lockSettlements')
  lock(
    @CurrentUser() user: StaffUser,
    @Body({ schema: lockPeriodSchema }) body: LockPeriod,
  ) {
    return this.locks.lock(user, body);
  }

  /** Mở khoá kỳ, bắt buộc lý do. */
  @Post('locks/unlock')
  @HttpCode(200)
  @Can(StaffPolicy, 'unlockSettlements')
  unlock(
    @CurrentUser() user: StaffUser,
    @Body({ schema: unlockPeriodSchema }) body: UnlockPeriod,
  ) {
    return this.locks.unlock(user, body);
  }
}
