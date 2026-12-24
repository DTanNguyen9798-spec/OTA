import { Injectable } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type ChannelReport,
  type ChannelReportDbRow,
  type ChannelReportQuery,
  toChannelReport,
} from './channel-report.js';

/**
 * `$1` khách sạn, `$2`/`$3` ngày đầu, ngày cuối (tính cả hai đầu, giờ khách sạn).
 * Hai mốc ngày khác nhau (docs mục 3): tổng theo ngày ghi nhận, công nợ theo ngày check-out,
 * nên một đơn vắt qua kỳ có thể chỉ nằm ở một bên.
 * Bỏ đơn chưa từng xác nhận (giữ chỗ hết hạn), như đối soát G2J.
 * Khoản đã hoàn hết bằng chuyển khoản (số phải nhận = 0) mà chưa nhận tiền thì không tính là
 * chuyển khoản chưa duyệt: không thể duyệt `matched`. Đã nhận tiền thì vẫn báo.
 */
const CHANNELS_SQL = `
WITH dated AS (
  SELECT s.*,
    (b.confirmed_at AT TIME ZONE h.timezone)::date
      BETWEEN $2::date AND $3::date AS in_rec,
    COALESCE(s.settle_on BETWEEN $2::date AND $3::date, false) AS in_set
  FROM booking_settlement s
  JOIN bookings b ON b.id = s.booking_id AND b.hotel_id = s.hotel_id
  JOIN hotels h ON h.id = s.hotel_id
  WHERE s.hotel_id = $1 AND b.confirmed_at IS NOT NULL
), x AS (
  SELECT d.*,
    in_rec AND state = 'counted' AS rec,
    in_set AND state = 'counted' AND channel_net_vnd IS NOT NULL AS settled,
    EXISTS (SELECT 1 FROM payment_reviews r
      WHERE r.booking_id = d.booking_id AND r.hotel_id = d.hotel_id
        AND (r.status IN ('pending', 're_review')
          OR (r.status = 'reviewed' AND r.outcome <> 'matched'))
        AND NOT (COALESCE(r.received_vnd, 0) = 0
          AND (SELECT sum(p.amount_vnd) FROM payments p
            WHERE p.method = 'banking'
              AND (p.id = r.payment_id OR p.corrects_id = r.payment_id)) = 0)) AS unconfirmed
  FROM dated d
  WHERE in_rec OR in_set
)
SELECT x.channel_code AS "channelCode", c.name AS "channelName",
  count(*) FILTER (WHERE rec)::int AS "recBookings",
  COALESCE(sum(commission_base_vnd) FILTER (WHERE rec), 0)::float8 AS "recValue",
  COALESCE(sum(hotel_collected_vnd) FILTER (WHERE rec), 0)::float8 AS "recCollected",
  COALESCE(sum(extra_collected_vnd) FILTER (WHERE rec), 0)::float8 AS "recExtra",
  count(*) FILTER (WHERE rec AND unconfirmed)::int AS "recBanking",
  count(*) FILTER (WHERE in_rec AND state = 'open')::int AS "recOpen",
  count(*) FILTER (WHERE in_rec AND state = 'not_counted')::int AS "recNotCounted",
  count(*) FILTER (WHERE in_rec AND state = 'needs_review')::int AS "recReview",
  count(*) FILTER (WHERE settled)::int AS "setBookings",
  COALESCE(sum(commission_vnd) FILTER (WHERE settled), 0)::float8 AS "setCommission",
  COALESCE(sum(service_fee_vnd) FILTER (WHERE settled), 0)::float8 AS "setFee",
  COALESCE(sum(channel_net_vnd) FILTER (WHERE settled), 0)::float8 AS "setNet",
  count(*) FILTER (WHERE in_set AND state = 'counted' AND NOT settled)::int AS "setMissing",
  count(*) FILTER (WHERE in_set AND state = 'open')::int AS "setOpen",
  count(*) FILTER (WHERE in_set AND state = 'needs_review')::int AS "setReview",
  count(*) FILTER (WHERE settled AND unconfirmed)::int AS "setBanking",
  -- Hiệu lực từ trước kỳ vẫn áp dụng trong kỳ, như view chọn theo settle_on.
  EXISTS (SELECT 1 FROM channel_terms t
    WHERE t.hotel_id = $1 AND t.channel_code = x.channel_code
      AND t.effective_from <= $3::date) AS "hasTerms",
  c.is_messaging AS "isMessaging"
FROM x JOIN channels c ON c.code = x.channel_code
GROUP BY x.channel_code, c.name, c.is_messaging
ORDER BY c.name, x.channel_code`;

/** Báo cáo tổng theo kênh. Chỉ đọc, không ghi database, không trả thông tin khách. */
@Injectable()
export class ChannelReportService {
  constructor(private readonly db: DatabaseService) {}

  async report(
    actor: StaffUser,
    query: ChannelReportQuery,
  ): Promise<ChannelReport> {
    const rows = await this.db.query<ChannelReportDbRow>(CHANNELS_SQL, [
      actor.hotelId,
      query.from,
      query.to,
    ]);
    return toChannelReport(query, rows);
  }
}
