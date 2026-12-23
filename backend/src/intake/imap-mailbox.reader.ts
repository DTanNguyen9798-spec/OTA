import { Logger } from '@nestjs/common';
import { ImapFlow } from 'imapflow';
import type { IntakeAccount } from './intake.config.js';
import {
  HEADER_FIELDS,
  type MailboxBatch,
  type MailboxCursor,
  type MailboxMessage,
  MailboxMessageError,
  type MailboxReader,
  pickUids,
  startUid,
} from './mailbox-reader.js';

/** Đọc Gmail qua IMAP. Mỗi lượt mở một kết nối rồi đóng: một phút mới đọc một lần. */
export class ImapMailboxReader implements MailboxReader {
  private readonly logger = new Logger(ImapMailboxReader.name);

  constructor(private readonly account: IntakeAccount) {}

  async read(
    cursor: MailboxCursor,
    limit: number,
    signal: AbortSignal,
  ): Promise<MailboxBatch> {
    signal.throwIfAborted();
    const client = new ImapFlow({
      host: 'imap.gmail.com',
      port: 993,
      secure: true,
      auth: { user: this.account.user, pass: this.account.password },
      // Log của thư viện có địa chỉ thư và header.
      logger: false,
      // Ngắn hơn hạn một lượt đọc của worker, để thư viện tự báo lỗi trước.
      connectionTimeout: 15_000,
    });
    // Không có listener thì lỗi socket làm sập tiến trình; lệnh đang chờ vẫn tự báo lỗi.
    client.on('error', () => {});
    // `close()` lúc đang kết nối không chắc làm `connect()` kết thúc: tự báo
    // lỗi, không để vòng đọc thư đứng mãi.
    let abort = () => {};
    const aborted = new Promise<never>((_, reject) => {
      abort = () => {
        client.close();
        reject(signal.reason as Error);
      };
    });
    signal.addEventListener('abort', abort, { once: true });
    try {
      await Promise.race([client.connect(), aborted]);
      // readOnly = lệnh EXAMINE: máy chủ thư từ chối mọi thay đổi.
      const mailbox = await client.mailboxOpen('INBOX', { readOnly: true });
      const uidValidity = Number(mailbox.uidValidity);
      const from = startUid(cursor, uidValidity);
      const found = await client.search({ uid: `${from}:*` }, { uid: true });
      // false = máy chủ thư từ chối lệnh. Không coi là hộp trống.
      if (!found) throw new Error('IMAP SEARCH loi');
      const uids = pickUids(found, from, limit);
      const messages: MailboxMessage[] = [];
      if (uids.length > 0) {
        const fetched = client.fetch(
          uids,
          { uid: true, internalDate: true, headers: HEADER_FIELDS },
          { uid: true },
        );
        for await (const message of fetched) {
          // Thiếu header thì báo lỗi để đọc lại lượt sau, không bỏ sót thư.
          if (!message.headers) {
            throw new MailboxMessageError(
              'IMAP FETCH thieu header',
              message.uid,
            );
          }
          messages.push({
            uid: message.uid,
            receivedAt: new Date(message.internalDate ?? Date.now()),
            headers: message.headers,
          });
        }
      }
      signal.throwIfAborted();
      // Thư bị xoá giữa SEARCH và FETCH thì bỏ qua được, nhưng phải để lại dấu. Chỉ ghi UID.
      const got = new Set(messages.map((m) => m.uid));
      const missing = uids.filter((uid) => !got.has(uid));
      if (missing.length > 0) {
        // FETCH có thể đứt giữa chừng mà không ném lỗi: hỏi lại máy chủ, thư còn đó thì
        // không dời mốc.
        const still = await client.search(
          { uid: missing.join(',') },
          { uid: true },
        );
        if (!still) throw new Error('IMAP SEARCH loi');
        const lost = still.find((uid) => missing.includes(uid));
        if (lost !== undefined) {
          throw new MailboxMessageError('IMAP FETCH thieu thu', lost);
        }
        this.logger.warn(`IMAP FETCH khong tra ve UID: ${missing.join(', ')}`);
      }
      return { uidValidity, lastUid: uids.at(-1) ?? from - 1, messages };
    } finally {
      signal.removeEventListener('abort', abort);
      client.close();
    }
  }
}
