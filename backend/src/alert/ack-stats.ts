import { z } from 'zod';

/**
 * Số đo nhận đơn của một khách sạn (docs/thiet-ke-nhan-don.md mục 6, "Kiểm soát chi phí"):
 * tỷ lệ đơn quầy nhận trong 60 giây và số tin nhắn dự phòng mỗi ngày. Chỉ đọc.
 *
 * Ngày theo múi giờ khách sạn. Đơn tính vào ngày nó bắt đầu chờ (`booking_acks.waiting_since`);
 * tin tính vào ngày gọi nhà cung cấp (`alert_messages.sending_at`), cùng cách đếm hạn mức.
 */
export interface AckStatsDay {
  /** `YYYY-MM-DD` theo múi giờ khách sạn. */
  day: string;
  /**
   * Đơn (không huỷ) cần nhận đã có kết quả: đã nhận, hoặc đã quá 60 giây. Đơn còn trong 60 giây đầu mà
   * chưa ai nhận thì chưa tính, để tỷ lệ hôm nay không bị kéo xuống.
   */
  orders: number;
  /** Nhận trước giờ báo lại (`acknowledged_at <= escalate_at`, tức 60 giây). */
  acknowledgedInTime: number;
  /** Nhận sau 60 giây. */
  acknowledgedLate: number;
  /**
   * Chưa ai nhận: còn chờ quá 60 giây. Đơn huỷ/hết hạn không tính vào số đo 60 giây (chủ dự án
   * chốt 22/12/2026), kể cả đã nhận trước khi huỷ; tin đã gửi cho đơn đó vẫn đếm ở `messages`,
   * bản ghi `booking_acks` vẫn giữ.
   */
  notAcknowledged: number;
  /** Tin đã tính vào hạn mức: đang gửi, nhà cung cấp đã nhận, chưa rõ kết quả. */
  messages: number;
}

export interface AckStatsView {
  timezone: string;
  /** Từ cũ tới mới, ngày cuối là hôm nay. Ngày không có gì vẫn có dòng, số bằng 0. */
  daily: AckStatsDay[];
  totals: Omit<AckStatsDay, 'day'>;
}

export const ACK_STATS_DAYS = { min: 1, max: 30, default: 7 } as const;

const daysMessage = `Số ngày từ ${ACK_STATS_DAYS.min} đến ${ACK_STATS_DAYS.max}`;

export const ackStatsQuerySchema = z.strictObject({
  days: z.coerce
    .number(daysMessage)
    .int(daysMessage)
    .min(ACK_STATS_DAYS.min, daysMessage)
    .max(ACK_STATS_DAYS.max, daysMessage)
    .default(ACK_STATS_DAYS.default),
});
export type AckStatsQuery = z.infer<typeof ackStatsQuerySchema>;

/**
 * `$1` khách sạn, `$2` múi giờ, `$3` số ngày tính cả hôm nay. Lọc theo `hotel_id` rồi mốc giờ;
 * Chỉ mục `booking_acks_hotel_waiting_since_idx` (hotel_id, waiting_since) phục vụ đúng hai điều kiện này.
 */
export const ACK_STATS_SQL = `
WITH bounds AS (
  SELECT (now() AT TIME ZONE $2)::date - ($3::int - 1) AS first_day,
         (now() AT TIME ZONE $2)::date AS last_day
), since AS (
  SELECT first_day, last_day, first_day::timestamp AT TIME ZONE $2 AS start_at FROM bounds
), days AS (
  SELECT d::date AS day
  FROM since, generate_series(first_day, last_day, interval '1 day') AS d
), acks AS (
  SELECT (a.waiting_since AT TIME ZONE $2)::date AS day,
    count(*) FILTER (WHERE a.status = 'acknowledged' OR a.escalate_at <= now()) AS orders,
    count(*) FILTER (WHERE a.status = 'acknowledged' AND a.acknowledged_at <= a.escalate_at)
      AS in_time,
    count(*) FILTER (WHERE a.status = 'acknowledged' AND a.acknowledged_at > a.escalate_at)
      AS late
  FROM booking_acks a
  JOIN bookings b ON b.id = a.booking_id AND b.hotel_id = a.hotel_id,
  since
  WHERE a.hotel_id = $1 AND a.waiting_since >= since.start_at
    AND b.status NOT IN ('cancelled', 'expired')
  GROUP BY 1
), msgs AS (
  SELECT (m.sending_at AT TIME ZONE $2)::date AS day, count(*) AS messages
  FROM alert_messages m, since
  WHERE m.hotel_id = $1 AND m.status IN ('sending', 'accepted', 'unknown')
    AND m.sending_at >= since.start_at
  GROUP BY 1
)
SELECT to_char(days.day, 'YYYY-MM-DD') AS day,
  coalesce(acks.orders, 0)::int AS orders,
  coalesce(acks.in_time, 0)::int AS "acknowledgedInTime",
  coalesce(acks.late, 0)::int AS "acknowledgedLate",
  coalesce(msgs.messages, 0)::int AS messages
FROM days
LEFT JOIN acks ON acks.day = days.day
LEFT JOIN msgs ON msgs.day = days.day
ORDER BY days.day`;
