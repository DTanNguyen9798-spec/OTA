import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { leftBetween, settlementOf } from './settlement-candidates.js';
import type {
  LockPeriod,
  SettlementPeriodRow,
  UnlockPeriod,
} from './settlement-lock.js';
import { settledChannelSql } from './settlement-period.js';

/**
 * Kỳ trong tháng của từng kênh có đối soát: kênh đã khai điều khoản, có đơn đã xác nhận ra
 * trong tháng, hoặc đang có khoá. `$1` khách sạn, `$2` ngày đầu tháng.
 * Kỳ đang khoá lấy nguyên theo dòng khoá, không tính lại theo điều khoản.
 */
const PERIODS_SQL = `
WITH bounds AS (
  SELECT $2::date AS first_day, ($2::date + interval '1 month - 1 day')::date AS last_day
), lines AS (
  SELECT s.channel_code, s.settle_on, s.state, s.commission_vnd, s.channel_net_vnd,
    -- Kênh nhắn tin (Zalo, Facebook...) chưa khai điều khoản: khách trả thẳng, không có
    -- công nợ để thiếu.
    s.channel_net_vnd IS NULL AND NOT (ch.is_messaging
      AND NOT EXISTS (SELECT 1 FROM channel_terms t
        WHERE t.hotel_id = s.hotel_id AND t.channel_code = s.channel_code
        AND t.effective_from <= s.settle_on)) AS missing_terms
  FROM bounds, ${settlementOf(`SELECT DISTINCT booking_id FROM (${leftBetween('$2::date', "$2::date + interval '1 month'")}) l`)}
    JOIN bookings b ON b.id = s.booking_id
    JOIN channels ch ON ch.code = s.channel_code
  WHERE s.hotel_id = $1 AND b.confirmed_at IS NOT NULL
    AND s.settle_on BETWEEN first_day AND last_day
), locks AS (
  SELECT l.* FROM settlement_locks l, bounds
  WHERE l.hotel_id = $1 AND l.period_from BETWEEN first_day AND last_day
), used AS (
  SELECT channel_code FROM lines UNION SELECT channel_code FROM locks
  UNION SELECT t.channel_code FROM channel_terms t, bounds
  WHERE t.hotel_id = $1 AND t.effective_from <= last_day
), periods AS (
  SELECT channel_code, period_from, period_to FROM locks
  UNION
  SELECT u.channel_code, p.period_from, p.period_to
  FROM used u, bounds,
    LATERAL (VALUES (first_day), (first_day + 15)) AS d (day),
    LATERAL settlement_period($1, u.channel_code, d.day) p
  WHERE NOT EXISTS (
    SELECT 1 FROM locks l WHERE l.channel_code = u.channel_code
      AND daterange(l.period_from, l.period_to, '[]')
        && daterange(p.period_from, p.period_to, '[]'))
)
SELECT p.channel_code AS "channelCode", c.name AS "channelName",
  p.period_from::text AS "from", p.period_to::text AS "to",
  p.period_to < (clock_timestamp() AT TIME ZONE h.timezone)::date AS ended,
  n.counted, n."missingTerms", n.open, n."needsReview",
  n."commissionVnd", n."channelNetVnd", l.locked_at AS "lockedAt", st.code AS "lockedBy"
FROM periods p
JOIN channels c ON c.code = p.channel_code
JOIN hotels h ON h.id = $1
CROSS JOIN LATERAL (
  SELECT count(*) FILTER (WHERE state = 'counted' AND NOT missing_terms)::int AS counted,
    count(*) FILTER (WHERE state = 'counted' AND missing_terms)::int AS "missingTerms",
    sum(commission_vnd) FILTER (WHERE state = 'counted' AND channel_net_vnd IS NOT NULL)::float8
      AS "commissionVnd",
    sum(channel_net_vnd) FILTER (WHERE state = 'counted')::float8 AS "channelNetVnd",
    count(*) FILTER (WHERE state = 'open')::int AS open,
    count(*) FILTER (WHERE state = 'needs_review')::int AS "needsReview"
  FROM lines x WHERE x.channel_code = p.channel_code
    AND x.settle_on BETWEEN p.period_from AND p.period_to
) n
LEFT JOIN locks l ON l.channel_code = p.channel_code AND l.period_from = p.period_from
LEFT JOIN staff st ON st.id = l.locked_by
WHERE ${settledChannelSql('$1', 'p.channel_code')}
ORDER BY c.name, p.channel_code, p.period_from`;

/**
 * Khoá và mở kỳ đối soát theo kênh (câu 52, 68). Việc chặn sửa đơn nằm ở trigger trong
 * database; ở đây giữ khoá tư vấn riêng để không có thay đổi dở nào lọt qua lúc khoá.
 */
@Injectable()
export class SettlementLockService {
  private readonly policy = new StaffPolicy();

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  list(actor: StaffUser, month: string): Promise<SettlementPeriodRow[]> {
    return this.db.query<SettlementPeriodRow>(PERIODS_SQL, [
      actor.hotelId,
      `${month}-01`,
    ]);
  }

  lock(actor: StaffUser, input: LockPeriod): Promise<SettlementPeriodRow> {
    return this.db.transaction(async (tx) => {
      const period = await this.lockedRead(tx, actor, input, 'lockSettlements');
      if (period.lockedAt) return period;
      if (!period.ended) {
        throw new ConflictException({
          statusCode: 409,
          message: 'Kỳ chưa hết, chưa khoá được',
          errorCode: 'settlement_period_not_ended',
        });
      }
      if (period.open > 0) {
        throw new ConflictException({
          statusCode: 409,
          message:
            `Kỳ còn ${period.open} đơn chưa kết thúc. ` +
            'Hãy trả phòng, chốt không đến hoặc huỷ các đơn này rồi khoá.',
          errorCode: 'settlement_period_has_open',
        });
      }
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO settlement_locks
           (hotel_id, channel_code, period_from, period_to, locked_by)
         VALUES ($1, $2, $3, $4, $5) RETURNING id`,
        [actor.hotelId, input.channelCode, period.from, period.to, actor.id],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'settlement.locked',
        target: { type: 'settlement_lock', id: rows[0].id },
        details: {
          channel: input.channelCode,
          from: period.from,
          to: period.to,
          counted: period.counted,
          missingTerms: period.missingTerms,
          needsReview: period.needsReview,
          // Số lúc khoá: sau này quy tắc tính có đổi thì còn mốc để so.
          commissionVnd: period.commissionVnd,
          channelNetVnd: period.channelNetVnd,
        },
      });
      return this.find(tx, actor, input);
    });
  }

  unlock(actor: StaffUser, input: UnlockPeriod): Promise<SettlementPeriodRow> {
    return this.db.transaction(async (tx) => {
      const period = await this.lockedRead(
        tx,
        actor,
        input,
        'unlockSettlements',
      );
      if (!period.lockedAt) return period;
      const { rows } = await tx.query<{ id: string }>(
        `DELETE FROM settlement_locks
         WHERE hotel_id = $1 AND channel_code = $2 AND period_from = $3 RETURNING id`,
        [actor.hotelId, input.channelCode, period.from],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'settlement.unlocked',
        target: { type: 'settlement_lock', id: rows[0].id },
        details: {
          channel: input.channelCode,
          from: period.from,
          to: period.to,
          reason: input.reason,
        },
      });
      return this.find(tx, actor, input);
    });
  }

  /**
   * Kiểm lại quyền, chờ mọi thay đổi dở của kênh xong rồi mới đọc kỳ. Giữ dòng nhân viên trong
   * lúc chờ nên không ai khoá, hạ vai trò xen vào được. Khoá nhân viên trước khoá tư vấn, cùng
   * thứ tự với ghi tiền (trigger lấy khoá tư vấn chung), nếu không thì deadlock qua lượt sửa
   * nhân viên đang giữ một dòng và chờ dòng kia.
   */
  private async lockedRead(
    tx: pg.ClientBase,
    actor: StaffUser,
    input: LockPeriod,
    can: 'lockSettlements' | 'unlockSettlements',
  ): Promise<SettlementPeriodRow> {
    if (!this.policy[can](await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền khoá, mở kỳ đối soát');
    }
    await tx.query(
      'SELECT pg_advisory_xact_lock(settlement_lock_key($1, $2))',
      [actor.hotelId, input.channelCode],
    );
    return this.find(tx, actor, input);
  }

  private async find(
    tx: pg.ClientBase,
    actor: StaffUser,
    { channelCode, from }: LockPeriod,
  ): Promise<SettlementPeriodRow> {
    const { rows } = await tx.query<SettlementPeriodRow>(PERIODS_SQL, [
      actor.hotelId,
      `${from.slice(0, 7)}-01`,
    ]);
    const period = rows.find(
      (r) => r.channelCode === channelCode && r.from === from,
    );
    if (!period) {
      throw new BadRequestException({
        statusCode: 400,
        message: 'Kênh không có kỳ đối soát bắt đầu ngày này',
        errorCode: 'settlement_period_unknown',
      });
    }
    return period;
  }
}
