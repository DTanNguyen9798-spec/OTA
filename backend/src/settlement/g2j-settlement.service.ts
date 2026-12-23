import { Injectable } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  G2J_CHANNEL,
  type G2jSettlementQuery,
  type G2jSettlementReport,
  type G2jSettlementRow,
  periodBounds,
  reportNotes,
  summarize,
} from './g2j-settlement.js';

/**
 * `$1` khách sạn, `$2` kênh, `$3`/`$4` ngày đầu, ngày cuối kỳ (tính cả hai đầu).
 * Bỏ đơn chưa từng xác nhận (giữ chỗ hết hạn): không phải đơn của kênh.
 * Không lấy cột tên, số điện thoại khách.
 * Khoản đã hoàn hết bằng chuyển khoản (số phải nhận = 0) mà chưa nhận tiền thì không tính là
 * chuyển khoản chưa duyệt: không thể duyệt `matched`. Đã nhận tiền thì vẫn báo.
 */
const LINES_SQL = `
SELECT s.booking_id AS "bookingId", b.code AS "bookingCode",
  s.external_code AS "externalCode", b.status AS "bookingStatus",
  b.non_refundable AS "nonRefundable", s.state, s.settle_on::text AS "settleOn",
  s.commission_base_vnd::float8 AS "commissionBaseVnd",
  s.hotel_collected_vnd::float8 AS "hotelCollectedVnd",
  s.extra_collected_vnd::float8 AS "extraCollectedVnd",
  s.commission_vnd::float8 AS "commissionVnd",
  s.service_fee_vnd::float8 AS "serviceFeeVnd",
  s.channel_net_vnd::float8 AS "channelNetVnd",
  (SELECT count(*) FROM payment_reviews r
   WHERE r.booking_id = s.booking_id AND r.hotel_id = s.hotel_id
     AND (r.status IN ('pending', 're_review')
       OR (r.status = 'reviewed' AND r.outcome <> 'matched'))
     AND NOT (COALESCE(r.received_vnd, 0) = 0
       AND (SELECT sum(p.amount_vnd) FROM payments p
         WHERE p.method = 'banking'
           AND (p.id = r.payment_id OR p.corrects_id = r.payment_id)) = 0))::int AS "bankingUnconfirmed"
FROM booking_settlement s
JOIN bookings b ON b.id = s.booking_id AND b.hotel_id = s.hotel_id
WHERE s.hotel_id = $1 AND s.channel_code = $2
  AND s.settle_on BETWEEN $3::date AND $4::date
  AND b.confirmed_at IS NOT NULL
ORDER BY s.settle_on, b.code, s.booking_id`;

const TERMS_SQL = `
SELECT settlement_cycle AS cycle FROM channel_terms
WHERE hotel_id = $1 AND channel_code = $2 AND effective_from <= $3::date
ORDER BY effective_from DESC LIMIT 1`;

// Khoá phủ hết kỳ của báo cáo (kênh đối soát theo tháng thì một khoá phủ cả hai nửa).
const LOCKED_SQL = `
SELECT 1 FROM settlement_locks
WHERE hotel_id = $1 AND channel_code = $2
  AND period_from <= $3::date AND period_to >= $4::date`;

/** Báo cáo đối soát G2J theo kỳ nửa tháng. Chỉ đọc, không ghi database, không ghi nhật ký. */
@Injectable()
export class G2jSettlementService {
  constructor(private readonly db: DatabaseService) {}

  async report(
    actor: StaffUser,
    query: G2jSettlementQuery,
  ): Promise<G2jSettlementReport> {
    const { month, half } = query;
    const { from, to } = periodBounds(month, half);
    const [rows, terms, locks] = await Promise.all([
      this.db.query<G2jSettlementRow>(LINES_SQL, [
        actor.hotelId,
        G2J_CHANNEL,
        from,
        to,
      ]),
      this.db.query<{ cycle: string | null }>(TERMS_SQL, [
        actor.hotelId,
        G2J_CHANNEL,
        // Ngày 1 như `settlement_period`: điều khoản đổi kỳ giữa tháng áp từ tháng sau.
        `${month}-01`,
      ]),
      this.db.query(LOCKED_SQL, [actor.hotelId, G2J_CHANNEL, from, to]),
    ]);
    const termsCycle = terms[0]?.cycle ?? null;
    const { totals, pending, lines } = summarize(rows);
    return {
      channelCode: G2J_CHANNEL,
      period: { month, half, from, to },
      termsCycle,
      totals,
      pending,
      lines,
      notes: reportNotes(pending, termsCycle, locks.length > 0),
    };
  }
}
