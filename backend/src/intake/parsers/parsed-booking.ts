import type { StayType } from '../../booking/booking.service.js';

/**
 * Vì sao không tách được, thư phải xem tay. Chỉ là mã lý do: không kèm nội dung thư, ghi log được.
 */
export type ParseFailure =
  /** Tiêu đề không phải đơn mới (huỷ, đổi giờ, quảng cáo...). */
  | 'not_new_booking'
  /** Thiếu trường, trường lặp hoặc sai dạng: kênh đổi mẫu thư, hay loại đơn chưa có mẫu. */
  | 'unexpected_format'
  /** Đọc được nhưng tự mâu thuẫn: mã khác tiêu đề, giờ ra trước giờ vào, lệch số phòng, số đêm. */
  | 'inconsistent';

export type ParseResult<T> =
  { ok: true; booking: T } | { ok: false; reason: ParseFailure };

/** Có tên khách: không ghi log. */
export interface ParsedBooking {
  externalCode: string;
  guestName: string | null;
  /** Nguyên chữ trong thư. null = không rõ, không phải chưa trả. */
  paymentStatus: string | null;
}

export interface G2jBooking extends ParsedBooking {
  /** Nguyên chữ trong thư, để tra bảng map hạng phòng. */
  roomTypeName: string;
  stayType: StayType;
  startsAt: Date;
  endsAt: Date;
  /** null = thiếu dòng tiền hoặc cộng không khớp: không đoán. */
  amounts: G2jAmounts | null;
}

export interface G2jAmounts {
  roomVnd: number;
  extraFeeVnd: number;
  productVnd: number;
  serviceFeeVnd: number;
  /** Số dương. Thư không nói phần nào G2J chịu, phần nào khách sạn chịu. */
  discountVnd: number;
  paidVnd: number;
}

export interface EzcloudBooking extends ParsedBooking {
  /** Kênh bán, nguyên chữ trong thư (`Agoda`, `cTrip`); chưa đổi sang mã kênh. */
  sourceName: string;
  /** Thư chỉ có ngày `YYYY-MM-DD`, không có giờ nhận, trả phòng. */
  checkInDate: string;
  checkOutDate: string;
  rooms: EzcloudRoom[];
  /** null = thiếu dòng tiền hoặc cộng không khớp: không đoán. */
  amounts: EzcloudAmounts | null;
}

export interface EzcloudRoom {
  roomTypeName: string;
  ratePlanName: string;
}

export interface EzcloudAmounts {
  /** Giá từng đêm, cùng thứ tự với `rooms`. */
  nightlyVnd: number[][];
  subtotalVnd: number;
  taxVnd: number;
  /** Số dương. */
  discountVnd: number;
  totalVnd: number;
  commissionVnd: number;
}
