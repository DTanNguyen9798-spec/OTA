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
  RAW_MAX_BYTES,
  startUid,
} from './mailbox-reader.js';

// Chừng này không có thêm thư nào về thì coi là FETCH bị treo. Cộng với thời gian kết nối vẫn
// phải ngắn hơn hạn một lượt đọc, nếu không thì không bao giờ đếm được lần treo.
const STALL_MS = 15_000;
// Số lần đọc riêng một thư không được thì chuyển thư đó cho người xem tay.
const MAX_FAILURES = 3;

/** Đọc Gmail qua IMAP. Mỗi lượt mở một kết nối rồi đóng: một phút mới đọc một lần. */
export class ImapMailboxReader implements MailboxReader {
  private readonly logger = new Logger(ImapMailboxReader.name);

  /**
   * Thư đầu tiên FETCH không trả về, và số lần đọc riêng nó không được. Chỉ nhớ trong bộ nhớ:
   * khởi động lại thì đếm lại, chậm thêm vài phút chứ không mất thư.
   */
  private suspect: {
    uidValidity: number;
    uid: number;
    failures: number;
  } | null = null;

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
    // `close()` không chắc làm lệnh đang chờ kết thúc: mọi lệnh phải đua với `aborted`,
    // không để vòng đọc thư đứng mãi.
    let abort = () => {};
    const aborted = new Promise<never>((_, reject) => {
      abort = () => {
        reject(signal.reason as Error);
        client.close();
      };
    });
    // Hết hạn đúng lúc không có lệnh nào chờ thì không thành lỗi không ai bắt.
    aborted.catch(() => {});
    signal.addEventListener('abort', abort, { once: true });
    const orAbort = <T>(command: Promise<T>) =>
      Promise.race([command, aborted]);
    const search = async (uid: string): Promise<number[]> => {
      const found = await orAbort(client.search({ uid }, { uid: true }));
      // false = máy chủ thư từ chối lệnh. Không coi là hộp trống.
      if (!found) throw new Error('IMAP SEARCH loi');
      return found;
    };
    try {
      await orAbort(client.connect());
      // readOnly = lệnh EXAMINE: máy chủ thư từ chối mọi thay đổi.
      const mailbox = await orAbort(
        client.mailboxOpen('INBOX', { readOnly: true }),
      );
      const uidValidity = Number(mailbox.uidValidity);
      const from = startUid(cursor, uidValidity);
      const found = pickUids(await search(`${from}:*`), from, limit);
      signal.throwIfAborted();
      if (
        this.suspect?.uid !== found[0] ||
        this.suspect?.uidValidity !== uidValidity
      ) {
        this.suspect = null;
      }
      // Đọc riêng thư nghi hỏng: lần này không trả nữa thì chắc chắn do nó.
      const uids = this.suspect ? found.slice(0, 1) : found;
      if (uids.length === 0) {
        return { uidValidity, lastUid: from - 1, messages: [] };
      }

      const fetched = await this.fetch(client, uids, signal, aborted);
      const { got } = fetched;
      let { end, error } = fetched;
      const missing = uids.filter((uid) => !got.has(uid));
      let stuck: number | undefined = missing[0];
      if (end === 'done' && missing.length > 0) {
        // Thư bị xoá giữa SEARCH và FETCH thì bỏ qua được. Nhưng FETCH có thể đứt giữa chừng
        // mà không ném lỗi: hỏi lại máy chủ, thư còn đó thì không dời mốc qua nó.
        try {
          const still = new Set(await search(missing.join(',')));
          stuck = missing.find((uid) => still.has(uid));
          const gone = missing.filter((uid) => !still.has(uid));
          if (gone.length > 0) {
            this.logger.warn(`IMAP FETCH khong tra ve UID: ${gone.join(', ')}`);
          }
        } catch (cause) {
          // Không hỏi được thì coi như mọi thư thiếu vẫn còn, `stuck` giữ thư thiếu đầu tiên.
          end = signal.aborted ? 'aborted' : 'failed';
          error = cause;
        }
      }
      // Chỉ giữ phần liền mạch trước thư kẹt: mốc là một số, không ghi được lỗ hổng.
      const done =
        stuck === undefined ? uids : uids.slice(0, uids.indexOf(stuck));
      const batch: MailboxBatch = {
        uidValidity,
        lastUid: done.at(-1) ?? from - 1,
        messages: done.flatMap((uid) => got.get(uid) ?? []),
      };
      if (stuck === undefined) return batch;
      if (end === 'aborted') {
        // Hết hạn chung có thể do mạng chậm, không đổ cho thư nào.
        if (done.length === 0) throw signal.reason;
        return batch;
      }
      if (end === 'failed') {
        // Mất kết nối không tính là lỗi của thư, nên không bao giờ tự bỏ qua thư. Nhưng có thư
        // lần nào cũng làm đứt kết nối: giữ phần đã nhận, ghi UID để người vận hành tìm ra.
        if (done.length === 0) {
          this.logger.warn(`IMAP loi khi dang doc UID ${stuck}`);
          throw error;
        }
        this.suspect = { uidValidity, uid: stuck, failures: 0 };
        this.logger.warn(`IMAP loi o UID ${stuck}, luot sau doc rieng`);
        return batch;
      }
      const alone = uids.length === 1;
      const failures = (this.suspect?.failures ?? 0) + (alone ? 1 : 0);
      // Giữ lại cả khi bỏ qua: ghi database hỏng thì lượt sau không phải đếm lại từ đầu.
      this.suspect = { uidValidity, uid: stuck, failures };
      if (failures >= MAX_FAILURES) {
        this.logger.warn(
          `Bo qua UID ${stuck} sau ${failures} lan khong doc duoc, dua vao can xem tay`,
        );
        return { ...batch, lastUid: stuck, unreadableUid: stuck };
      }
      if (done.length === 0) {
        throw new MailboxMessageError('IMAP FETCH khong tra thu', stuck);
      }
      this.logger.warn(`IMAP FETCH dung o UID ${stuck}, luot sau doc rieng`);
      return batch;
    } finally {
      signal.removeEventListener('abort', abort);
      client.close();
    }
  }

  /**
   * Lấy header và thư gốc, trả về những thư đã nhận kể cả khi FETCH đứng hoặc lỗi giữa chừng (`failed`,
   * kèm `error`): để người gọi giữ phần đã nhận.
   */
  private async fetch(
    client: ImapFlow,
    uids: number[],
    signal: AbortSignal,
    aborted: Promise<never>,
  ): Promise<{
    got: Map<number, MailboxMessage>;
    end: 'done' | 'stalled' | 'aborted' | 'failed';
    error?: unknown;
  }> {
    const got = new Map<number, MailboxMessage>();
    // Không dùng `for await`: thoát giữa chừng nó gọi `return()`, mà `return()` của
    // generator đang treo thì cũng treo theo.
    const fetched = client.fetch(
      uids,
      {
        uid: true,
        internalDate: true,
        headers: HEADER_FIELDS,
        source: { maxLength: RAW_MAX_BYTES },
      },
      { uid: true },
    );
    for (;;) {
      let timer: NodeJS.Timeout | undefined;
      const stalled = new Promise<'stalled'>((resolve) => {
        timer = setTimeout(() => resolve('stalled'), STALL_MS);
      });
      try {
        const next = await Promise.race([fetched.next(), stalled, aborted]);
        if (next === 'stalled') return { got, end: 'stalled' };
        if (next.done) return { got, end: 'done' };
        const { uid, internalDate, headers, source } = next.value;
        // Thiếu header thì coi như chưa nhận được thư.
        if (headers) {
          got.set(uid, {
            uid,
            receivedAt: new Date(internalDate ?? Date.now()),
            headers,
            raw: source,
          });
        }
      } catch (error) {
        if (signal.aborted) return { got, end: 'aborted' };
        return { got, end: 'failed', error };
      } finally {
        clearTimeout(timer);
      }
    }
  }
}
