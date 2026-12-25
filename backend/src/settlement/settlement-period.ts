import { ConflictException } from '@nestjs/common';
import pg from 'pg';
import { z } from 'zod';

/**
 * Kỳ đối soát của một đơn và luật sửa đơn theo kỳ (docs/nghiep-vu-khach-san.md, mục 3):
 * kỳ đã qua thì cảnh báo, người dùng xác nhận mới ghi; kỳ đã khoá thì chặn. Bảng
 * `settlement_locks` và các trigger `..._settlement_lock` chặn thêm ở database.
 */
export interface SettlementPeriod {
  /** `YYYY-MM-DD`, tính cả hai đầu. */
  from: string;
  to: string;
  /** Ngày cuối kỳ đã qua, theo múi giờ khách sạn. */
  ended: boolean;
  locked: boolean;
}

/** Người dùng đã đọc cảnh báo kỳ đã qua (409 `settlement_period_ended`). */
export const confirmEndedPeriodSchema = z.boolean().optional();

/**
 * Kênh khách trả thẳng tại khách sạn hoặc trên app: không đối soát với ai nên không cảnh
 * báo, không khoá, trừ khi có khai điều khoản. `$1` khách sạn, `$2` kênh ở nơi gọi.
 */
export const settledChannelSql = (hotel: string, channel: string) =>
  `(${channel} NOT IN ('walk_in', 'direct') OR EXISTS (
     SELECT 1 FROM channel_terms ct
     WHERE ct.hotel_id = ${hotel} AND ct.channel_code = ${channel}))`;

/** `2026-01-05`, `2026-01-15` -> `05/01–15/01/2026`. */
export function periodLabel(from: string, to: string): string {
  const [, fromMonth, fromDay] = from.split('-');
  const [year, toMonth, toDay] = to.split('-');
  return `${fromDay}/${fromMonth}–${toDay}/${toMonth}/${year}`;
}

/**
 * `null` = chưa có gì để đối soát: kênh khách trả thẳng, hoặc đơn chưa kết thúc (thu tiền,
 * trả phòng của khách ở quá giờ qua kỳ mới không phải là sửa kỳ cũ).
 */
export async function readSettlementPeriod(
  tx: pg.ClientBase,
  bookingId: string,
): Promise<SettlementPeriod | null> {
  const { rows } = await tx.query<SettlementPeriod>(
    `SELECT p.period_from::text AS "from", p.period_to::text AS "to",
       p.period_to < (now() AT TIME ZONE h.timezone)::date AS ended,
       EXISTS (SELECT 1 FROM settlement_locks l
         WHERE l.hotel_id = s.hotel_id AND l.channel_code = s.channel_code
           AND s.settle_on BETWEEN l.period_from AND l.period_to) AS locked
     FROM booking_settlement s JOIN hotels h ON h.id = s.hotel_id
     CROSS JOIN LATERAL settlement_period(s.hotel_id, s.channel_code, s.settle_on) p
     WHERE s.booking_id = $1 AND s.state <> 'open' AND s.settle_on IS NOT NULL
       AND ${settledChannelSql('s.hotel_id', 's.channel_code')}`,
    [bookingId],
  );
  return rows[0] ?? null;
}

/**
 * Kỳ đối soát đơn sẽ rơi vào khi kết thúc, kể cả lúc còn `open` (đơn vừa nhập đang giữ chỗ,
 * lượt chưa chốt): ngày ra muộn nhất của các lượt (giờ trả thật, chưa trả thì giờ ra hẹn), theo
 * múi giờ khách sạn, như `settlement_assert_unlocked`. `null` = kênh khách trả thẳng.
 */
export async function readNewBookingPeriod(
  tx: pg.ClientBase,
  bookingId: string,
): Promise<SettlementPeriod | null> {
  const { rows } = await tx.query<SettlementPeriod>(
    `SELECT p.period_from::text AS "from", p.period_to::text AS "to",
       p.period_to < (now() AT TIME ZONE h.timezone)::date AS ended,
       EXISTS (SELECT 1 FROM settlement_locks l
         WHERE l.hotel_id = b.hotel_id AND l.channel_code = b.channel_code
           AND d.settle_on BETWEEN l.period_from AND l.period_to) AS locked
     FROM bookings b JOIN hotels h ON h.id = b.hotel_id
     CROSS JOIN LATERAL (
       SELECT (max(COALESCE(br.checked_out_at, br.ends_at)) AT TIME ZONE h.timezone)::date
         AS settle_on
       FROM booking_rooms br WHERE br.booking_id = b.id) d
     CROSS JOIN LATERAL settlement_period(b.hotel_id, b.channel_code, d.settle_on) p
     WHERE b.id = $1 AND d.settle_on IS NOT NULL
       AND ${settledChannelSql('b.hotel_id', 'b.channel_code')}`,
    [bookingId],
  );
  return rows[0] ?? null;
}

/** Kỳ đã khoá: 409. Kỳ đã qua mà chưa xác nhận: 409. Trả phần ghi thêm vào nhật ký. */
export function checkSettlementPeriod(
  period: SettlementPeriod | null,
  confirmed = false,
  /** Nhập đơn mới (giữ chỗ): lời báo nói về nhập đơn, không phải sửa đơn. */
  newBooking = false,
): { endedPeriodFrom: string; endedPeriodTo: string } | undefined {
  if (!period) return undefined;
  if (period.locked) throw periodLocked(period, undefined, newBooking);
  if (!period.ended) return undefined;
  if (!confirmed) {
    const label = periodLabel(period.from, period.to);
    throw new ConflictException({
      statusCode: 409,
      message: newBooking
        ? `Giờ ra của đơn thuộc kỳ đối soát ${label} đã qua. Nhập đơn lúc này làm ` +
          'đổi số đã đối soát với kênh nên cần xác nhận. App không hiện hộp xác ' +
          'nhận thì cập nhật app rồi nhập lại.'
        : `Đơn thuộc kỳ đối soát ${label} đã qua. ` +
          'Đổi lúc này có thể làm lệch số đã đối soát với kênh.',
      errorCode: 'settlement_period_ended',
    });
  }
  return { endedPeriodFrom: period.from, endedPeriodTo: period.to };
}

export const periodLocked = (
  period?: Pick<SettlementPeriod, 'from' | 'to'>,
  cause?: unknown,
  newBooking = false,
) =>
  new ConflictException(
    {
      statusCode: 409,
      message:
        `${newBooking ? 'Giờ ra của đơn' : 'Đơn'} thuộc kỳ đối soát ` +
        `${period ? `${periodLabel(period.from, period.to)} ` : ''}` +
        (newBooking
          ? 'đã khoá, không nhập được. Cần nhập thì Chủ mở khoá kỳ trước.'
          : 'đã khoá, không sửa được. Cần sửa thì Chủ mở khoá kỳ trước.'),
      errorCode: 'settlement_period_locked',
    },
    { cause },
  );

/** Lỗi từ các trigger `..._settlement_lock`. */
export const isPeriodLockedError = (error: unknown) =>
  error instanceof pg.DatabaseError &&
  error.constraint === 'settlement_period_locked';

export async function translatePeriodLocked<T>(
  work: () => Promise<T>,
): Promise<T> {
  try {
    return await work();
  } catch (error) {
    if (isPeriodLockedError(error)) throw periodLocked(undefined, error);
    throw error;
  }
}
