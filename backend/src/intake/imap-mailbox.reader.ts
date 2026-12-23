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
    });
    // Không có listener thì lỗi socket làm sập tiến trình; lệnh đang chờ vẫn tự báo lỗi.
    client.on('error', () => {});
    const abort = () => client.close();
    signal.addEventListener('abort', abort, { once: true });
    try {
      await client.connect();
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
      return { uidValidity, lastUid: uids.at(-1) ?? from - 1, messages };
    } finally {
      signal.removeEventListener('abort', abort);
      client.close();
    }
  }
}
