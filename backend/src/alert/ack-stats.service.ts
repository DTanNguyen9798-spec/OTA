import { Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  ACK_STATS_SQL,
  type AckStatsDay,
  type AckStatsView,
} from './ack-stats.js';
import {
  LATE_ACKS_SQL,
  type LateAckStaff,
  type LateAcksView,
} from './late-acks.js';

type Row = Omit<AckStatsDay, 'notAcknowledged'>;

/** Số đo nhận đơn của khách sạn người đăng nhập. Không nhận `hotelId` từ client. */
@Injectable()
export class AckStatsService {
  constructor(private readonly db: DatabaseService) {}

  async get(actor: StaffUser, days: number): Promise<AckStatsView> {
    const timezone = await this.timezone(actor);
    const rows = await this.db.query<Row>(ACK_STATS_SQL, [
      actor.hotelId,
      timezone,
      days,
    ]);
    const daily = rows.map((r): AckStatsDay => ({
      ...r,
      notAcknowledged: r.orders - r.acknowledgedInTime - r.acknowledgedLate,
    }));
    const totals = {
      orders: 0,
      acknowledgedInTime: 0,
      acknowledgedLate: 0,
      notAcknowledged: 0,
      messages: 0,
    };
    for (const d of daily) {
      totals.orders += d.orders;
      totals.acknowledgedInTime += d.acknowledgedInTime;
      totals.acknowledgedLate += d.acknowledgedLate;
      totals.notAcknowledged += d.notAcknowledged;
      totals.messages += d.messages;
    }
    return { timezone, daily, totals };
  }

  /** Đơn nhận trễ theo từng nhân viên trong tháng `YYYY-MM`, để đánh giá KPI. */
  async late(actor: StaffUser, month: string): Promise<LateAcksView> {
    const timezone = await this.timezone(actor);
    const staff = await this.db.query<LateAckStaff>(LATE_ACKS_SQL, [
      actor.hotelId,
      timezone,
      `${month}-01`,
    ]);
    return { month, timezone, staff };
  }

  private async timezone(actor: StaffUser): Promise<string> {
    const [hotel] = await this.db.query<{ timezone: string }>(
      'SELECT timezone FROM hotels WHERE id = $1',
      [actor.hotelId],
    );
    if (!hotel) throw new NotFoundException('Không tìm thấy khách sạn');
    return hotel.timezone;
  }
}
