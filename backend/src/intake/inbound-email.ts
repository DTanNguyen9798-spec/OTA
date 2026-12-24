import { z } from 'zod';

export const INBOUND_EMAIL_STATUSES = ['needs_manual', 'handled'] as const;
export type InboundEmailStatus = (typeof INBOUND_EMAIL_STATUSES)[number];

/** Vì sao thư phải xem tay. Chỉ `not_parsed` là nhận ra khách sạn. */
export type InboundEmailReason =
  | 'not_parsed'
  | 'no_hotel_code'
  | 'unknown_hotel_code'
  | 'ambiguous_hotel_code'
  /** Máy chủ thư không trả về thư: dòng giữ chỗ, không có người gửi và mã thư thật. */
  | 'unreadable';

export const INBOUND_EMAIL_LIMIT = 200;

/** Bỏ trống là hàng "Cần xem tay". */
export const inboundEmailQuerySchema = z.strictObject({
  status: z
    .enum(INBOUND_EMAIL_STATUSES, 'Trạng thái thư không hợp lệ')
    .default('needs_manual'),
});
export type InboundEmailQuery = z.infer<typeof inboundEmailQuerySchema>;

export interface InboundEmailView {
  id: string;
  receivedAt: Date;
  /** Địa chỉ người gửi: dữ liệu cá nhân, không ghi log. */
  sender: string | null;
  /** Để tìm thư gốc trong hộp thư (Gmail: `rfc822msgid:<mã>`). */
  messageId: string;
  status: InboundEmailStatus;
  reason: InboundEmailReason;
  handledAt: Date | null;
}

/** Thư gốc đã giải mã. Có tên, số điện thoại khách: không ghi log. */
export interface InboundEmailRawView {
  id: string;
  /** Chữ thô (`readableEmail`), có thể chứa ký tự HTML: không được dựng thành HTML. */
  content: string;
  /** Thư dài hơn phần được lưu: chỉ có `RAW_MAX_BYTES` byte đầu. */
  truncated: boolean;
  /** Lúc thư gốc tự xoá. */
  expiresAt: Date;
}
