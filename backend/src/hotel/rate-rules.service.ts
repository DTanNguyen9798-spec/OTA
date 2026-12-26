import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import type pg from 'pg';
import { type AuditAction, AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  MAX_RATE_RULES,
  RATE_RULE_KEYS,
  type RateRuleInput,
  type RateRuleView,
} from './rate-rules.js';

const ruleMissing = () =>
  new NotFoundException({
    statusCode: 404,
    message: 'Không tìm thấy giá riêng',
    errorCode: 'rate_rule_not_found',
  });
const roomTypeMissing = () =>
  new NotFoundException({
    statusCode: 404,
    message: 'Không tìm thấy hạng phòng',
    errorCode: 'room_type_not_found',
  });
const ruleChanged = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Giá riêng vừa được sửa từ nơi khác. Xem bản mới rồi nhập lại',
    errorCode: 'rate_rule_changed',
  });
const tooManyRules = () =>
  new ConflictException({
    statusCode: 409,
    message: `Mỗi hạng phòng có tối đa ${MAX_RATE_RULES} giá riêng. Xoá bớt giá cũ rồi thêm`,
    errorCode: 'too_many_rate_rules',
  });

/** Tiền tối đa 1 tỷ (CHECK) nên đổi bigint sang float8 không mất số. */
const COLUMNS = `ru.id, ru.room_type_id AS "roomTypeId", ru.name,
  to_char(ru.date_from, 'YYYY-MM-DD') AS "dateFrom", to_char(ru.date_to, 'YYYY-MM-DD') AS "dateTo",
  ru.weekdays,
  to_char(ru.time_from, 'HH24:MI') AS "timeFrom", to_char(ru.time_to, 'HH24:MI') AS "timeTo",
  ru.hour_first_hours AS "hourFirstHours", ru.hour_first_vnd::float8 AS "hourFirstVnd",
  ru.hour_extra_vnd::float8 AS "hourExtraVnd", ru.night_vnd::float8 AS "nightVnd",
  ru.day_vnd::float8 AS "dayVnd", ru.updated_at AS "updatedAt"`;

/** Theo thứ tự `RATE_RULE_KEYS`. */
const valuesOf = (rule: RateRuleInput) => RATE_RULE_KEYS.map((k) => rule[k]);

/** Dạng ghi được vào nhật ký, cũng dùng để so hai bản: thứ [6, 7] thành "6,7". */
const plain = (value: RateRuleInput[keyof RateRuleInput] | undefined) =>
  Array.isArray(value) ? value.join(',') : (value ?? null);

/** Các trường khác nhau giữa hai bản, dạng `<trường>From` và `<trường>To`. */
function changes(
  before: RateRuleInput | null,
  after: RateRuleInput | null,
): Record<string, string | number | null> {
  const details: Record<string, string | number | null> = {};
  for (const key of RATE_RULE_KEYS) {
    const from = plain(before?.[key]);
    const to = plain(after?.[key]);
    if (from === to) continue;
    details[`${key}From`] = from;
    details[`${key}To`] = to;
  }
  return details;
}

/**
 * Khoá hạng phòng rồi mới đếm bằng câu riêng (READ COMMITTED), để hai người thêm cùng lúc
 * không vượt trần.
 */
async function lockTypeWithRoom(
  tx: pg.PoolClient,
  hotelId: string,
  roomTypeId: string,
): Promise<void> {
  const { rowCount } = await tx.query(
    `SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
    [roomTypeId, hotelId],
  );
  if (!rowCount) throw roomTypeMissing();
  const { rows } = await tx.query<{ n: number }>(
    `SELECT count(*)::int AS n FROM room_rate_rules WHERE room_type_id = $1`,
    [roomTypeId],
  );
  if (rows[0].n >= MAX_RATE_RULES) throw tooManyRules();
}

async function lockRule(
  tx: pg.PoolClient,
  hotelId: string,
  id: string,
): Promise<RateRuleView> {
  const { rows } = await tx.query<RateRuleView>(
    `SELECT ${COLUMNS} FROM room_rate_rules ru
     WHERE ru.id = $1 AND ru.hotel_id = $2 FOR UPDATE`,
    [id, hotelId],
  );
  if (rows.length === 0) throw ruleMissing();
  return rows[0];
}

/** App cũ không gửi mốc thì không so. */
function assertSeen(rule: RateRuleView, expectedUpdatedAt?: string): void {
  if (
    expectedUpdatedAt !== undefined &&
    new Date(expectedUpdatedAt).getTime() !== rule.updatedAt.getTime()
  ) {
    throw ruleChanged();
  }
}

/**
 * Giá riêng của khách sạn người đăng nhập. Không nhận `hotelId` từ client; luật hay hạng của
 * khách sạn khác trả 404. Chỉ đổi giá app Khách tính từ nay về sau: đơn đã giữ có giá chụp
 * trong `bookings.quoted_price_vnd`.
 *
 * THỨ TỰ KHOÁ: nhân viên (`lockActor`) -> room_rate_rules (một dòng) -> room_types (một dòng).
 */
@Injectable()
export class RateRulesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageRoomRates(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa giá riêng');
    }
  }

  list(actor: StaffUser): Promise<RateRuleView[]> {
    return this.db.query<RateRuleView>(
      `SELECT ${COLUMNS} FROM room_rate_rules ru
       JOIN room_types rt ON rt.id = ru.room_type_id
       WHERE ru.hotel_id = $1
       ORDER BY rt.sort_order, rt.code, ru.created_at, ru.id`,
      [actor.hotelId],
    );
  }

  create(actor: StaffUser, input: RateRuleInput): Promise<RateRuleView> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      await lockTypeWithRoom(tx, actor.hotelId, input.roomTypeId);
      const { rows } = await tx.query<RateRuleView>(
        `INSERT INTO room_rate_rules AS ru (hotel_id, room_type_id, name, date_from, date_to,
           weekdays, time_from, time_to, hour_first_hours, hour_first_vnd, hour_extra_vnd,
           night_vnd, day_vnd)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
         RETURNING ${COLUMNS}`,
        [actor.hotelId, ...valuesOf(input)],
      );
      await this.record(
        tx,
        actor,
        'hotel.rate_rule_created',
        rows[0].id,
        changes(null, input),
      );
      return rows[0];
    });
  }

  /** Thay cả luật, giữ nguyên lúc tạo. Chỉ ghi nhật ký khi có đổi thật, kèm cũ và mới. */
  update(
    actor: StaffUser,
    id: string,
    input: RateRuleInput,
    expectedUpdatedAt?: string,
  ): Promise<RateRuleView> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const before = await lockRule(tx, actor.hotelId, id);
      const details = changes(before, input);
      // Giống bản muốn lưu thì coi như xong, để gửi lại sau lỗi mạng không bị 409.
      if (Object.keys(details).length === 0) return before;
      assertSeen(before, expectedUpdatedAt);
      if (input.roomTypeId !== before.roomTypeId) {
        await lockTypeWithRoom(tx, actor.hotelId, input.roomTypeId);
      }
      const { rows } = await tx.query<RateRuleView>(
        `UPDATE room_rate_rules AS ru SET room_type_id = $3, name = $4, date_from = $5,
           date_to = $6, weekdays = $7, time_from = $8, time_to = $9, hour_first_hours = $10,
           hour_first_vnd = $11, hour_extra_vnd = $12, night_vnd = $13, day_vnd = $14
         WHERE ru.id = $1 AND ru.hotel_id = $2
         RETURNING ${COLUMNS}`,
        [id, actor.hotelId, ...valuesOf(input)],
      );
      await this.record(tx, actor, 'hotel.rate_rule_updated', id, details);
      return rows[0];
    });
  }

  remove(
    actor: StaffUser,
    id: string,
    expectedUpdatedAt?: string,
  ): Promise<void> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const before = await lockRule(tx, actor.hotelId, id);
      assertSeen(before, expectedUpdatedAt);
      await tx.query(
        `DELETE FROM room_rate_rules WHERE id = $1 AND hotel_id = $2`,
        [id, actor.hotelId],
      );
      await this.record(
        tx,
        actor,
        'hotel.rate_rule_deleted',
        id,
        changes(before, null),
      );
    });
  }

  private record(
    tx: pg.PoolClient,
    actor: StaffUser,
    action: AuditAction,
    id: string,
    details: Record<string, string | number | null>,
  ): Promise<void> {
    return this.audit.record(tx, {
      hotelId: actor.hotelId,
      actorId: actor.id,
      action,
      target: { type: 'rate_rule', id },
      details,
    });
  }
}
