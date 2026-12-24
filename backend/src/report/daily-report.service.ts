import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import { REVIEW_NOT_MATCHED } from '../settlement/unconfirmed-banking.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type DailyReport,
  type DailyReportDbRow,
  type DailyReportQuery,
  toDailyReport,
} from './daily-report.js';

/**
 * `$1` khách sạn, `$2` ngày, `$3` múi giờ khách sạn.
 * - Chuyển phòng = đóng lượt cũ, mở lượt mới có `moved_from_id`: lượt vào bỏ lượt mới, lượt ra
 *   bỏ lượt cũ.
 * - Chuyển khoản chưa xác nhận là phần của số thu vào chưa trừ, nên khoản đã hoàn/sửa hết vẫn tính.
 * - Huỷ: đơn chưa từng xác nhận (giữ chỗ bị bỏ, hết hạn) không tính.
 * - Không đến: mỗi đơn một lần, theo giờ hẹn sớm nhất trong các phòng không đến. Bỏ đơn đã huỷ
 *   sau đó (đã nằm ở số huỷ) và đơn có phòng khách đã đến.
 * - Khoản chờ duyệt: đếm như hàng chờ duyệt (`PaymentReviewService.queue`).
 */
const REPORT_SQL = `
WITH d AS (
  SELECT $2::date::timestamp AT TIME ZONE $3 AS day_start,
    ($2::date + 1)::timestamp AT TIME ZONE $3 AS day_end
), money AS (
  SELECT p.method, p.amount_vnd,
    p.amount_vnd > 0 AND EXISTS (SELECT 1 FROM payment_reviews r
      WHERE r.payment_id = p.id AND ${REVIEW_NOT_MATCHED}) AS unconfirmed
  FROM payments p, d
  WHERE p.hotel_id = $1 AND p.created_at >= day_start AND p.created_at < day_end
), sums AS (
  SELECT
    COALESCE(sum(amount_vnd) FILTER (WHERE method = 'cash' AND amount_vnd > 0), 0)::float8
      AS "cashReceived",
    COALESCE(-sum(amount_vnd) FILTER (WHERE method = 'cash' AND amount_vnd < 0), 0)::float8
      AS "cashReduced",
    COALESCE(sum(amount_vnd) FILTER (WHERE method = 'banking' AND amount_vnd > 0), 0)::float8
      AS "bankingReceived",
    COALESCE(-sum(amount_vnd) FILTER (WHERE method = 'banking' AND amount_vnd < 0), 0)::float8
      AS "bankingReduced",
    COALESCE(sum(amount_vnd) FILTER (WHERE method = 'banking' AND unconfirmed), 0)::float8
      AS "bankingUnconfirmed"
  FROM money
)
SELECT sums.*,
  (SELECT count(*) FROM booking_rooms br, d
    WHERE br.hotel_id = $1 AND br.moved_from_id IS NULL
      AND br.checked_in_at >= day_start AND br.checked_in_at < day_end)::int AS "checkedIn",
  (SELECT count(*) FROM booking_rooms br, d
    WHERE br.hotel_id = $1
      AND br.checked_out_at >= day_start AND br.checked_out_at < day_end
      AND NOT EXISTS (SELECT 1 FROM booking_rooms n
        WHERE n.moved_from_id = br.id))::int AS "checkedOut",
  (SELECT count(*) FROM bookings b, d
    WHERE b.hotel_id = $1 AND b.status = 'cancelled' AND b.confirmed_at IS NOT NULL
      AND b.cancelled_at >= day_start AND b.cancelled_at < day_end)::int AS "cancelled",
  (SELECT count(*) FROM (
    SELECT min(br.starts_at) FILTER (WHERE br.status = 'no_show') AS starts_at
    FROM booking_rooms br
    JOIN bookings b ON b.id = br.booking_id AND b.hotel_id = br.hotel_id
    WHERE br.hotel_id = $1 AND b.status <> 'cancelled'
      AND br.booking_id IN (SELECT x.booking_id FROM booking_rooms x, d
        WHERE x.hotel_id = $1 AND x.status = 'no_show'
          AND x.starts_at >= day_start AND x.starts_at < day_end)
    GROUP BY br.booking_id
    HAVING count(*) FILTER (WHERE br.status IN ('checked_in', 'checked_out')) = 0
  ) ns, d WHERE ns.starts_at >= day_start AND ns.starts_at < day_end)::int AS "noShow",
  (SELECT count(*) FROM payment_reviews r
    WHERE r.hotel_id = $1 AND r.status IN ('pending', 're_review'))::int AS "pendingReviews"
FROM sums`;

/** Báo cáo ngày của khách sạn người đăng nhập. Chỉ đọc; không trả thông tin khách, mã đơn. */
@Injectable()
export class DailyReportService {
  constructor(private readonly db: DatabaseService) {}

  async report(
    actor: StaffUser,
    { date }: DailyReportQuery,
  ): Promise<DailyReport> {
    const [hotel] = await this.db.query<{ today: string; timezone: string }>(
      `SELECT to_char((now() AT TIME ZONE timezone)::date, 'YYYY-MM-DD') AS today, timezone
       FROM hotels WHERE id = $1`,
      [actor.hotelId],
    );
    if (!hotel) throw new NotFoundException('Không tìm thấy khách sạn');
    if (date > hotel.today) {
      throw new BadRequestException('Chưa tới ngày này, chưa có báo cáo');
    }
    const [row] = await this.db.query<DailyReportDbRow>(REPORT_SQL, [
      actor.hotelId,
      date,
      hotel.timezone,
    ]);
    return toDailyReport(date, hotel.today, row);
  }
}
