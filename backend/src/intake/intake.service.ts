import { createHash } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import {
  hotelCode,
  messageKey,
  parseHeaders,
  senderAddress,
} from './email-headers.js';
import type { InboundEmailReason } from './inbound-email.js';
import type {
  MailboxBatch,
  MailboxCursor,
  MailboxMessage,
  MailboxReader,
} from './mailbox-reader.js';

const POLL_EVERY_SECONDS = 60;
// Phải ngắn hơn POLL_EVERY_SECONDS, nếu không máy chủ khác đọc chồng lên lượt đang dở.
const READ_TIMEOUT_MS = 45_000;
const BATCH_SIZE = 100;

export interface PollResult {
  /** Số thư mới đã ghi, không tính thư trùng. */
  saved: number;
}

/**
 * Đọc hộp thư hệ thống và ghi `inbound_emails`. Chỉ ghi thư vào hàng "cần xem tay": không
 * tạo đơn, không đụng tồn phòng (docs/thiet-ke-nhan-don-email.md, lát 3).
 */
@Injectable()
export class IntakeService {
  constructor(private readonly db: DatabaseService) {}

  /** Đọc một lượt. null = chưa tới giờ, hoặc máy chủ khác đang giữ lượt này. */
  async poll(
    mailbox: string,
    reader: MailboxReader,
    stopping?: AbortSignal,
  ): Promise<PollResult | null> {
    const account = createHash('sha256')
      .update(`${mailbox}\nINBOX`)
      .digest('hex');
    const cursor = await this.claim(account);
    if (!cursor) return null;
    // Ngoài transaction: chờ mạng trong transaction là giữ khoá database.
    const timeout = AbortSignal.timeout(READ_TIMEOUT_MS);
    const batch = await reader.read(
      cursor,
      BATCH_SIZE,
      stopping ? AbortSignal.any([stopping, timeout]) : timeout,
    );
    return this.save(account, mailbox, cursor, batch);
  }

  private async claim(account: string): Promise<MailboxCursor | undefined> {
    const rows = await this.db.query<MailboxCursor>(
      `INSERT INTO inbound_mailboxes AS m (account_key, next_poll_at)
       VALUES ($1, now() + make_interval(secs => $2))
       ON CONFLICT (account_key) DO UPDATE
         SET next_poll_at = excluded.next_poll_at WHERE m.next_poll_at <= now()
       RETURNING m.uid_validity::float8 AS "uidValidity", m.last_uid::float8 AS "lastUid"`,
      [account, POLL_EVERY_SECONDS],
    );
    return rows[0];
  }

  /** Ghi thư và mốc đã đọc trong một transaction: lỗi giữa chừng thì lượt sau đọc lại. */
  private save(
    account: string,
    mailbox: string,
    cursor: MailboxCursor,
    batch: MailboxBatch,
  ): Promise<PollResult> {
    return this.db.transaction(async (tx) => {
      const moved = await tx.query(
        `UPDATE inbound_mailboxes
         SET uid_validity = $4, last_uid = $5, updated_at = now()
         WHERE account_key = $1 AND uid_validity IS NOT DISTINCT FROM $2::bigint
           AND last_uid = $3`,
        [
          account,
          cursor.uidValidity,
          cursor.lastUid,
          batch.uidValidity,
          batch.lastUid,
        ],
      );
      // Lượt khác đã ghi rồi (lượt này bị treo quá lâu): để lượt đó quyết định.
      if (moved.rowCount === 0) return { saved: 0 };
      let saved = 0;
      for (const message of batch.messages) {
        saved += await this.insert(
          tx,
          account,
          mailbox,
          batch.uidValidity,
          message,
        );
      }
      if (batch.unreadableUid !== undefined) {
        saved += await this.insertUnreadable(
          tx,
          account,
          batch.uidValidity,
          batch.unreadableUid,
        );
      }
      return { saved };
    });
  }

  /** Không biết khách sạn nào nên để quản trị hệ thống mở hộp thư xem. */
  private async insertUnreadable(
    tx: pg.ClientBase,
    account: string,
    uidValidity: number,
    uid: number,
  ): Promise<number> {
    const reason: InboundEmailReason = 'unreadable';
    const { rowCount } = await tx.query(
      `INSERT INTO inbound_emails
         (message_id, uid_validity, uid, received_at, reason)
       VALUES ($1, $2, $3, now(), $4)
       ON CONFLICT ON CONSTRAINT inbound_emails_message_key DO NOTHING`,
      [
        messageKey([], `${account}:${uidValidity}:${uid}`),
        uidValidity,
        uid,
        reason,
      ],
    );
    return rowCount ?? 0;
  }

  private async insert(
    tx: pg.ClientBase,
    account: string,
    mailbox: string,
    uidValidity: number,
    message: MailboxMessage,
  ): Promise<number> {
    const headers = parseHeaders(message.headers);
    const { hotelId, reason } = await this.recognize(
      tx,
      hotelCode(headers, mailbox),
    );
    const { rowCount } = await tx.query(
      `INSERT INTO inbound_emails
         (hotel_id, message_id, uid_validity, uid, received_at, sender, reason)
       VALUES ($1, $2, $3, $4, $5, $6, $7)
       ON CONFLICT ON CONSTRAINT inbound_emails_message_key DO NOTHING`,
      [
        hotelId,
        messageKey(headers, `${account}:${uidValidity}:${message.uid}`),
        uidValidity,
        message.uid,
        message.receivedAt,
        senderAddress(headers),
        reason,
      ],
    );
    return rowCount ?? 0;
  }

  private async recognize(
    tx: pg.ClientBase,
    result: ReturnType<typeof hotelCode>,
  ): Promise<{ hotelId: string | null; reason: InboundEmailReason }> {
    if (result.kind === 'none') {
      return { hotelId: null, reason: 'no_hotel_code' };
    }
    if (result.kind === 'ambiguous') {
      return { hotelId: null, reason: 'ambiguous_hotel_code' };
    }
    const { rows } = await tx.query<{ id: string }>(
      'SELECT id FROM hotels WHERE code = $1',
      [result.code],
    );
    return rows[0]
      ? { hotelId: rows[0].id, reason: 'not_parsed' }
      : { hotelId: null, reason: 'unknown_hotel_code' };
  }
}
