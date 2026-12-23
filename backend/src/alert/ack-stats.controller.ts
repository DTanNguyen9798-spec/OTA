import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { type AckStatsQuery, ackStatsQuerySchema } from './ack-stats.js';
import { AckStatsService } from './ack-stats.service.js';
import { type LateAcksQuery, lateAcksQuerySchema } from './late-acks.js';

/** Tỷ lệ đơn nhận trong 60 giây và số tin nhắn mỗi ngày của khách sạn người đăng nhập. */
@Controller('hotel/ack-stats')
export class AckStatsController {
  constructor(private readonly stats: AckStatsService) {}

  @Get()
  @Can(StaffPolicy, 'viewAckStats')
  get(
    @CurrentUser() user: StaffUser,
    @Query({ schema: ackStatsQuerySchema }) query: AckStatsQuery,
  ) {
    return this.stats.get(user, query.days);
  }

  /** `?month=YYYY-MM`: đơn nhận trễ theo từng nhân viên, chỉ mã đơn, mã nhân viên, thời gian. */
  @Get('late')
  @Can(StaffPolicy, 'viewAckStats')
  late(
    @CurrentUser() user: StaffUser,
    @Query({ schema: lateAcksQuerySchema }) query: LateAcksQuery,
  ) {
    return this.stats.late(user, query.month);
  }
}
