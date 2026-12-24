export const MAILBOX_READER = Symbol('MailboxReader');

/** Đọc tới đâu. `uidValidity` null = chưa đọc lần nào. */
export interface MailboxCursor {
  uidValidity: number | null;
  lastUid: number;
}

export interface MailboxMessage {
  uid: number;
  receivedAt: Date;
  /** Khối header thô (chỉ các trường trong `HEADER_FIELDS`), không có nội dung thư. */
  headers: Buffer;
  /**
   * Thư gốc, tối đa `RAW_MAX_BYTES` byte đầu. Có tên, số điện thoại khách: chỉ được ghi vào
   * `inbound_email_raw`, không ghi log.
   */
  raw?: Buffer;
}

/** Khớp ràng buộc `inbound_email_raw_size`. Thư đặt phòng nhỏ hơn nhiều; chặn thư kèm tệp lớn. */
export const RAW_MAX_BYTES = 262_144;

export interface MailboxBatch {
  uidValidity: number;
  /** UID lớn nhất đã xét, kể cả thư vừa bị xoá giữa chừng. */
  lastUid: number;
  messages: MailboxMessage[];
  /**
   * Thư máy chủ thư nhiều lần không trả về, `lastUid` đã qua nó. Người gọi phải ghi lại cho
   * người xem tay, không được bỏ im lặng.
   */
  unreadableUid?: number;
}

/** Lỗi ở một thư cụ thể. Chỉ mang UID để ghi log, không mang dữ liệu trong thư. */
export class MailboxMessageError extends Error {
  override readonly name = 'MailboxMessageError';

  constructor(
    message: string,
    readonly uid: number,
  ) {
    super(message);
  }
}

/** Không lấy Subject: tiêu đề có thể chứa tên khách. */
export const HEADER_FIELDS = ['message-id', 'from', 'delivered-to', 'to'];

/**
 * Cổng đọc hộp thư, chỉ đọc: không đánh dấu đã xem, không gắn nhãn, không xoá. Trả về các
 * thư cũ nhất sau `cursor`, tối đa `limit`; gặp thư không lấy được thì chỉ trả phần trước nó.
 * `uidValidity` khác `cursor` thì đọc lại từ đầu.
 */
export interface MailboxReader {
  read(
    cursor: MailboxCursor,
    limit: number,
    signal: AbortSignal,
  ): Promise<MailboxBatch>;
}

/** UID phải đọc tiếp theo, tính từ `cursor` và UIDVALIDITY hiện tại của hộp thư. */
export function startUid(cursor: MailboxCursor, uidValidity: number): number {
  return cursor.uidValidity === uidValidity ? cursor.lastUid + 1 : 1;
}

/**
 * Chọn UID cho một lượt. IMAP hiểu `n:*` là luôn kèm thư cuối cùng, kể cả khi UID của nó nhỏ
 * hơn n, nên phải lọc lại.
 */
export function pickUids(found: number[], from: number, limit: number) {
  return found
    .filter((uid) => uid >= from)
    .sort((a, b) => a - b)
    .slice(0, limit);
}
