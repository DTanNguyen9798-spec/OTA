import { z } from 'zod';

/**
 * Đơn nhận trễ theo lễ tân trong một tháng, để đánh giá KPI (chủ dự án chốt 22/12/2026,
 * câu 53): chỉ mã đơn, mã nhân viên và thời gian, không có tên khách hay tên nhân viên.
 */
export interface LateAckOrder {
  bookingCode: string;
  /** `YYYY-MM-DD HH:MM:SS` theo múi giờ khách sạn: lúc đơn bắt đầu chờ. */
  waitingSince: string;
  acknowledgedAt: string;
  /** Số giây từ lúc chờ tới lúc nhận, luôn trên 60. */
  waitedSeconds: number;
}

export interface LateAckStaff {
  staffCode: string;
  /** Mọi đơn người này đã nhận trong tháng, kể cả nhận kịp. */
  acknowledged: number;
  late: number;
  /** Mới nhất trước. */
  lateOrders: LateAckOrder[];
}

export interface LateAcksView {
  month: string;
  timezone: string;
  /** Người có đơn nhận trong tháng, nhiều đơn trễ nhất trước. */
  staff: LateAckStaff[];
}

const monthMessage = { message: 'Tháng dạng YYYY-MM, năm 2000–2099' };

export const lateAcksQuerySchema = z.strictObject({
  month: z
    .string(monthMessage)
    .regex(/^20\d{2}-(0[1-9]|1[0-2])$/, monthMessage),
});
export type LateAcksQuery = z.infer<typeof lateAcksQuerySchema>;

/**
 * `$1` khách sạn, `$2` múi giờ, `$3` ngày đầu tháng. Cùng cách đếm với ACK_STATS_SQL: tính theo
 * ngày đơn bắt đầu chờ, trễ là `acknowledged_at > escalate_at`, bỏ đơn huỷ/hết hạn.
 */
export const LATE_ACKS_SQL = `
SELECT s.code AS "staffCode",
  count(*)::int AS acknowledged,
  (count(*) FILTER (WHERE a.acknowledged_at > a.escalate_at))::int AS late,
  coalesce(
    json_agg(
      json_build_object(
        'bookingCode', b.code,
        'waitingSince', to_char(a.waiting_since AT TIME ZONE $2, 'YYYY-MM-DD HH24:MI:SS'),
        'acknowledgedAt', to_char(a.acknowledged_at AT TIME ZONE $2, 'YYYY-MM-DD HH24:MI:SS'),
        'waitedSeconds', ceil(extract(epoch FROM a.acknowledged_at - a.waiting_since))::int
      ) ORDER BY a.waiting_since DESC, b.code
    ) FILTER (WHERE a.acknowledged_at > a.escalate_at),
    '[]'
  ) AS "lateOrders"
FROM booking_acks a
JOIN bookings b ON b.id = a.booking_id AND b.hotel_id = a.hotel_id
JOIN staff s ON s.id = a.acknowledged_by AND s.hotel_id = a.hotel_id
WHERE a.hotel_id = $1 AND a.status = 'acknowledged'
  AND a.waiting_since >= $3::date::timestamp AT TIME ZONE $2
  AND a.waiting_since < ($3::date + interval '1 month') AT TIME ZONE $2
  AND b.status NOT IN ('cancelled', 'expired')
GROUP BY s.id, s.code
ORDER BY late DESC, s.code`;
