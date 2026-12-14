/** Nhà cung cấp tin nhắn (SMS, Zalo...). `null` khi `ALERT_PROVIDER=none`. */
export const ALERT_PROVIDER = Symbol('AlertProvider');

export interface AlertProvider {
  readonly name: string;
  /** true: gửi lại cùng messageId thì nhà cung cấp tự bỏ tin trùng. */
  readonly deduplicates: boolean;
  send(message: AlertMessage, signal: AbortSignal): Promise<SendResult>;
}

/** Ba giá trị duy nhất được đưa vào tin. Không có tên, số điện thoại, biệt danh khách. */
export interface BookingWaitingParams {
  hotelCode: string;
  bookingCode: string;
  /** Giờ bắt đầu chờ theo múi giờ khách sạn, dạng HH:MM. */
  waitingSince: string;
}

export interface AlertMessage {
  messageId: string;
  to: string;
  /** Không truyền câu chữ: có nơi bắt gửi theo mẫu đã duyệt. */
  template: 'booking_waiting';
  params: BookingWaitingParams;
}

export type SendResult =
  | { outcome: 'accepted'; providerMessageId?: string; costVnd?: number }
  // Chỉ dùng khi CHẮC CHẮN tin chưa được gửi.
  | { outcome: 'rejected'; code: string; retryable: boolean }
  | { outcome: 'unknown'; code: string };

/** Mẫu tin Q7, không dấu, vừa một SMS 160 ký tự. Không kèm đường dẫn. */
export function renderBookingWaiting({
  hotelCode,
  bookingCode,
  waitingSince,
}: BookingWaitingParams): string {
  return `[${hotelCode}] Don ${bookingCode} cho nhan tu ${waitingSince}. Mo app Le tan de nhan don.`;
}
