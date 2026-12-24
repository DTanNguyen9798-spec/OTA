import {
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { BOOKING_RULES_SELECT, type BookingRules } from './booking-rules.js';
import type { UpdateBookingRules } from './booking-rules.schemas.js';

const hotelMissing = () => new NotFoundException('Không tìm thấy khách sạn');

const KEYS = ['maxHours', 'bookableDays', 'dayLastStartHour'] as const;

/** Quy tắc nhận khách của khách sạn người đăng nhập. Không nhận `hotelId` từ client. */
@Injectable()
export class BookingRulesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageBookingRules(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa quy tắc nhận khách');
    }
  }

  async get(actor: StaffUser): Promise<BookingRules> {
    const [row] = await this.db.query<{ rules: BookingRules }>(
      `SELECT ${BOOKING_RULES_SELECT} AS rules FROM hotels h WHERE h.id = $1`,
      [actor.hotelId],
    );
    if (!row) throw hotelMissing();
    return row.rules;
  }

  /** Chỉ ghi nhật ký khi có giá trị đổi thật, kèm giá trị cũ và mới. */
  update(actor: StaffUser, input: UpdateBookingRules): Promise<BookingRules> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const { rows: before } = await tx.query<{ rules: BookingRules }>(
        `SELECT ${BOOKING_RULES_SELECT} AS rules FROM hotels h
         WHERE h.id = $1 FOR NO KEY UPDATE`,
        [actor.hotelId],
      );
      if (before.length === 0) throw hotelMissing();
      const { rows } = await tx.query<{ rules: BookingRules }>(
        `UPDATE hotels h SET
           guest_max_hours = COALESCE($2, guest_max_hours),
           guest_bookable_days = COALESCE($3, guest_bookable_days),
           guest_day_last_start_hour = COALESCE($4, guest_day_last_start_hour)
         WHERE h.id = $1 RETURNING ${BOOKING_RULES_SELECT} AS rules`,
        [
          actor.hotelId,
          input.maxHours ?? null,
          input.bookableDays ?? null,
          input.dayLastStartHour ?? null,
        ],
      );
      const old = before[0].rules;
      const updated = rows[0].rules;
      const details: Record<string, number> = {};
      for (const key of KEYS) {
        if (old[key] !== updated[key]) {
          details[`${key}From`] = old[key];
          details[`${key}To`] = updated[key];
        }
      }
      if (Object.keys(details).length > 0) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'hotel.booking_rules_updated',
          target: { type: 'hotel', id: actor.hotelId },
          details,
        });
      }
      return updated;
    });
  }
}
