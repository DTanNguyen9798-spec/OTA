import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { type AckStatsQuery, ackStatsQuerySchema } from './ack-stats.js';
import { AckStatsService } from './ack-stats.service.js';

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
}
