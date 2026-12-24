import { Inject, Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import pg from 'pg';
import { alertContactContext } from '../alert/alert-contact.service.js';
import {
  ALERT_PROVIDER,
  type AlertMessage,
  type AlertProvider,
  type BookingWaitingParams,
  type SendResult,
} from '../alert/alert-provider.js';
import { USED_TODAY_SQL } from '../alert/alert-settings.js';
import { ALERT_CONFIG, type AlertConfig } from '../alert/alert.config.js';
import { FieldCrypto } from '../crypto/field-crypto.js';
import { DatabaseService } from '../database/database.service.js';

/** Vì sao không lập hoặc không gửi tin. Ghi vào `alert_messages.error_code`. */
type SkipReason =
  | 'acknowledged'
  | 'closed'
  | 'booking_inactive'
  | 'stay_ended'
  | 'disabled'
  | 'contact_removed'
  | 'daily_limit'
  | 'hotel_code_missing';

export interface EscalationRound {
  /** Tin `sending` quá hạn (worker chết) vừa chuyển sang `unknown`. */
  lost: number;
  /** Tin `pending` vừa lập. */
  planned: number;
  /** Số lần đã gọi nhà cung cấp. */
  sent: number;
}

interface BookingState {
  bookingStatus: string;
  ackStatus: string;
  beforeEnd: boolean;
  enabled: boolean;
  hotelCode: string | null;
  bookingCode: string;
  waitingSince: string;
}

interface SendJob {
  id: string;
  hotelId: string;
  contactId: string;
  attempts: number;
  phoneEncrypted: string;
  params: BookingWaitingParams;
}

/**
 * Báo lại bằng tin nhắn khi đơn chờ nhận quá 60 giây (docs/thiet-ke-nhan-don.md, mục 4).
 * Nguồn sự thật là `booking_acks.escalate_at`; mọi phép so giờ dùng đồng hồ PostgreSQL.
 * Chạy được nhiều tiến trình. Chọn **thà sót một tin còn hơn gửi trùng**: tin đã gọi nhà
 * cung cấp mà không rõ kết quả thì thành `unknown`, không bao giờ tự gửi lại.
 */
@Injectable()
export class EscalationWorker implements OnModuleDestroy {
  private readonly logger = new Logger(EscalationWorker.name);
  private readonly stopping = new AbortController();
  private loop?: Promise<void>;
  /**
   * Vòng vừa rồi có bước lấy đầy một lô và xử lý trọn lô đó, nên có thể còn đơn tồn:
   * làm tiếp ngay, không nghỉ. Lô có mục không tiến được thì vẫn nghỉ để không quay vòng rỗng.
   */
  private backlog = false;

  /**
   * Đơn lập tin lỗi, lâu chưa thử lại nhất đứng đầu. Xếp sau các đơn chưa lỗi, để đủ một lô
   * đơn lỗi không chặn hàng.
   */
  private readonly planFailed = new Set<string>();
  private limitListener: ((hotelId: string) => void) | null = null;

  constructor(
    private readonly db: DatabaseService,
    private readonly crypto: FieldCrypto,
    @Inject(ALERT_CONFIG) private readonly config: AlertConfig,
    @Inject(ALERT_PROVIDER) private readonly provider: AlertProvider | null,
  ) {}

  /** `ALERT_PROVIDER=none` thì không chạy: đơn và nút nhận vẫn hoạt động như thường. */
  start(): void {
    if (!this.provider) {
      this.logger.log('Tat bao lai bang tin nhan (ALERT_PROVIDER=none)');
      return;
    }
    if (this.loop) throw new Error('EscalationWorker da chay');
    this.logger.log(`Bao lai bang tin nhan qua ${this.provider.name}`);
    this.loop = this.run();
  }

  /**
   * Gọi sau khi một tin bị bỏ vì hết hạn mức trong ngày (đã commit), để báo cho quầy biết
   * tin nhắn dự phòng đang tắt. Chỉ là báo nhanh, mất cũng không sao: app tự hỏi lại
   * `GET /hotel/alert-settings` mỗi lần nối kênh.
   */
  onDailyLimit(listener: (hotelId: string) => void): void {
    this.limitListener = listener;
  }

  async onModuleDestroy(): Promise<void> {
    this.stopping.abort();
    await this.loop;
  }

  /** Một vòng: dọn tin treo, lập tin cho đơn tới hạn, gửi tin tới giờ. */
  async runOnce(): Promise<EscalationRound> {
    // Kiểm tra trước: không có nhà cung cấp thì không lập tin nào.
    this.requireProvider();
    // Bước này lỗi thì các bước sau vẫn chạy: tin đã lập vẫn được gửi.
    const errors: unknown[] = [];
    this.backlog = false;
    const step = async (work: () => Promise<number>) => {
      try {
        return await work();
      } catch (error) {
        errors.push(error);
        return 0;
      }
    };
    const lost = await step(() => this.markLost());
    const planned = await step(() => this.planDue());
    const sent = await step(() => this.sendDue());
    if (errors.length) throw errors[0];
    return { lost, planned, sent };
  }

  private requireProvider(): AlertProvider {
    if (!this.provider) throw new Error('Chua cau hinh ALERT_PROVIDER');
    return this.provider;
  }

  private async run(): Promise<void> {
    const { signal } = this.stopping;
    while (!signal.aborted) {
      let more = false;
      try {
        await this.runOnce();
        more = this.backlog;
      } catch (error) {
        this.logger.error(`Vong bao lai loi: ${errorCode(error)}`);
      }
      if (!more) await sleep(this.config.pollMs, signal);
    }
  }

  /** Worker chết giữa lúc gọi nhà cung cấp: không biết tin đã đi chưa, nên không gửi lại. */
  async markLost(): Promise<number> {
    const rows = await this.db.query<{ id: string }>(
      `UPDATE alert_messages
       SET status = 'unknown', error_code = 'worker_lost', finished_at = clock_timestamp()
       WHERE status = 'sending' AND sending_at < now() - make_interval(secs => $1)
       RETURNING id`,
      [this.config.lostAfterSeconds],
    );
    for (const { id } of rows) {
      this.logger.warn(`Tin #${id} dang gui thi worker mat: chuyen unknown`);
    }
    return rows.length;
  }

  // ---------------------------------------------------------------- Bước A, lập tin

  /** Bước A. Tách riêng để test dừng được giữa hai bước. */
  async planDue(): Promise<number> {
    this.requireProvider();
    // Không khoá: chỉ để biết đơn nào cần xét, kiểm tra lại sau khi khoá.
    const due = await this.db.query<{ bookingId: string }>(
      `SELECT booking_id AS "bookingId" FROM booking_acks
       WHERE status = 'waiting' AND escalated_at IS NULL AND escalate_at <= now()
       ORDER BY array_position($2::uuid[], booking_id) NULLS FIRST, escalate_at LIMIT $1`,
      [this.config.batchSize, [...this.planFailed]],
    );
    // Lô chưa đầy: mọi đơn còn chờ đều nằm trong lô, bỏ các đơn đã nhận hoặc đã huỷ.
    if (due.length < this.config.batchSize) this.planFailed.clear();
    let planned = 0;
    let done = 0;
    for (const { bookingId } of due) {
      // Một đơn lỗi không chặn các đơn khác. Đơn đó chưa có escalated_at nên vòng sau xét lại.
      try {
        const inserted = await this.db.transaction((tx) =>
          this.plan(tx, bookingId),
        );
        this.planFailed.delete(bookingId);
        if (inserted === null) continue;
        planned += inserted;
        done++;
      } catch (error) {
        // Xoá rồi thêm: vừa lỗi thì xuống cuối, các đơn lỗi thay phiên nhau được thử lại.
        this.planFailed.delete(bookingId);
        this.planFailed.add(bookingId);
        this.logger.error(
          `Lap tin cho don ${bookingId} loi: ${errorCode(error)}`,
        );
      }
    }
    if (done === this.config.batchSize) this.backlog = true;
    return planned;
  }

  /** Trả số tin vừa lập, hoặc null nếu chưa xét được đơn này (đang bị khoá, đã xét rồi). */
  private async plan(
    tx: pg.PoolClient,
    bookingId: string,
  ): Promise<number | null> {
    // Khoá bookings trước (cùng thứ tự với huỷ đơn và nhận đơn). Đang bận thì để vòng sau.
    const { rows: locked } = await tx.query<{ hotelId: string }>(
      `SELECT hotel_id AS "hotelId" FROM bookings WHERE id = $1 FOR UPDATE SKIP LOCKED`,
      [bookingId],
    );
    if (!locked[0]) return null;
    const { hotelId } = locked[0];
    const { rowCount } = await tx.query(
      `SELECT 1 FROM booking_acks
       WHERE booking_id = $1 AND status = 'waiting' AND escalated_at IS NULL
         AND escalate_at <= now()
       FOR UPDATE`,
      [bookingId],
    );
    if (!rowCount) return null;

    let planned = 0;
    if (!skipReason(await bookingState(tx, bookingId))) {
      const inserted = await tx.query(
        `INSERT INTO alert_messages (hotel_id, booking_id, contact_id)
         SELECT hotel_id, $1, id FROM alert_contacts WHERE hotel_id = $2 AND is_active
         ON CONFLICT (booking_id, contact_id) DO NOTHING`,
        [bookingId, hotelId],
      );
      planned = inserted.rowCount ?? 0;
    }
    // Đánh dấu cả khi không lập tin nào (tính năng tắt, quá giờ ra, chưa có số): đơn này
    // đã xét xong, bật tính năng hay thêm số sau đó cũng không nhắn muộn cho nó.
    await tx.query(
      'UPDATE booking_acks SET escalated_at = clock_timestamp() WHERE booking_id = $1',
      [bookingId],
    );
    return planned;
  }

  // ---------------------------------------------------------------- Bước B, gửi

  /** Bước B. Trả số lần đã gọi nhà cung cấp. */
  async sendDue(): Promise<number> {
    const provider = this.requireProvider();
    const due = await this.db.query<{ id: string; bookingId: string }>(
      `SELECT id, booking_id AS "bookingId" FROM alert_messages
       WHERE status = 'pending' AND available_at <= now()
       ORDER BY available_at, id LIMIT $1`,
      [this.config.batchSize],
    );
    // Gửi song song có giới hạn: nhà cung cấp chậm không làm cạn pool database.
    let next = 0;
    let sent = 0;
    let stuck = 0;
    const errors: unknown[] = [];
    const lane = async () => {
      while (next < due.length) {
        const message = due[next++];
        try {
          const outcome = await this.sendOne(provider, message);
          if (outcome === 'sent') sent++;
          if (outcome === 'stuck') stuck++;
        } catch (error) {
          errors.push(error);
        }
      }
    };
    await Promise.all(
      Array.from(
        { length: Math.min(this.config.sendConcurrency, due.length) },
        lane,
      ),
    );
    // Lỗi ở đây là lỗi database khi ghi kết quả. Tin còn `sending` thì sau đó thành `unknown`.
    if (errors.length) throw errors[0];
    if (due.length === this.config.batchSize && !stuck) this.backlog = true;
    return sent;
  }

  /**
   * `sent`: đã gọi nhà cung cấp. `skipped`: không gọi. `stuck`: chuẩn bị lỗi hoặc đang tắt
   * máy, tin có thể vẫn tới hạn.
   */
  private async sendOne(
    provider: AlertProvider,
    message: { id: string; bookingId: string },
  ): Promise<'sent' | 'skipped' | 'stuck'> {
    // Đang tắt máy chủ: để nguyên `pending`, tiến trình sau gửi.
    if (this.stopping.signal.aborted) return 'stuck';
    let job: SendJob | null;
    let limitHotel: string | null = null;
    try {
      job = await this.db.transaction((tx) =>
        this.prepare(tx, provider, message.id, message.bookingId, (hotelId) => {
          limitHotel = hotelId;
        }),
      );
    } catch (error) {
      await this.prepareFailed(message.id, error);
      return 'stuck';
    }
    if (limitHotel) this.reportDailyLimit(limitHotel);
    if (!job) return 'skipped';
    if (this.stopping.signal.aborted) {
      // Chưa gọi nhà cung cấp nên chắc chắn chưa gửi: trả nguyên về `pending`, không tính là
      // một lần thử, không lùi giờ, để tiến trình sau gửi ngay.
      await this.db.query(
        `UPDATE alert_messages SET status = 'pending', attempts = attempts - 1
         WHERE id = $1 AND status = 'sending' AND attempts = $2`,
        [job.id, job.attempts],
      );
      return 'stuck';
    }

    let to: string;
    try {
      // Giải mã ngay trước khi gọi, không giữ số ở đâu khác.
      to = this.crypto.decrypt(
        job.phoneEncrypted,
        alertContactContext(job.hotelId, job.contactId),
      );
    } catch {
      // Chưa gọi nhà cung cấp nên chắc chắn chưa gửi.
      await this.finish(job, {
        outcome: 'rejected',
        code: 'decrypt_failed',
        retryable: false,
      });
      return 'skipped';
    }
    const result = await this.call(provider, {
      messageId: job.id,
      to,
      template: 'booking_waiting',
      params: job.params,
    });
    await this.finish(job, result);
    return 'sent';
  }

  /**
   * Bước chuẩn bị lỗi (chưa gọi nhà cung cấp, nên chắc chắn chưa gửi): lùi giờ thử lại để
   * tin lỗi cố định không chiếm chỗ của tin khác mỗi vòng, quá số lần thì `failed`.
   */
  private async prepareFailed(id: string, error: unknown): Promise<void> {
    this.logger.error(`Chuan bi tin #${id} loi: ${errorCode(error)}`);
    try {
      const rows = await this.db.query<{ status: string }>(
        `UPDATE alert_messages SET prepare_failures = prepare_failures + 1,
           status = CASE WHEN prepare_failures + 1 >= $2 THEN 'failed' ELSE status END,
           error_code = CASE WHEN prepare_failures + 1 >= $2 THEN 'prepare_failed'
             ELSE error_code END,
           finished_at = CASE WHEN prepare_failures + 1 >= $2 THEN clock_timestamp() END,
           available_at = now() + make_interval(secs => $3)
         WHERE id = $1 AND status = 'pending' RETURNING status`,
        [id, this.config.maxPrepareFailures, this.config.retryDelaySeconds],
      );
      if (rows[0]?.status === 'failed') {
        this.logger.warn(`Tin #${id} failed: chuan bi loi qua nhieu lan`);
      }
    } catch (again) {
      // Database hỏng hẳn: để nguyên, vòng sau thử lại.
      this.logger.error(
        `Khong ghi duoc loi cua tin #${id}: ${errorCode(again)}`,
      );
    }
  }

  /** Kiểm tra lại đơn còn chờ và hạn mức, rồi chuyển `pending` -> `sending`. */
  private async prepare(
    tx: pg.PoolClient,
    provider: AlertProvider,
    id: string,
    bookingId: string,
    onDailyLimit: (hotelId: string) => void,
  ): Promise<SendJob | null> {
    // Thứ tự khoá: bookings -> booking_acks -> alert_messages -> hotel_alert_settings.
    await tx.query('SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE', [
      bookingId,
    ]);
    await tx.query(
      'SELECT 1 FROM booking_acks WHERE booking_id = $1 FOR UPDATE',
      [bookingId],
    );
    const { rows } = await tx.query<{
      hotelId: string;
      contactId: string;
      phoneEncrypted: string | null;
    }>(
      `SELECT m.hotel_id AS "hotelId", m.contact_id AS "contactId",
         c.phone_encrypted AS "phoneEncrypted"
       FROM alert_messages m JOIN alert_contacts c ON c.id = m.contact_id
       WHERE m.id = $1 AND m.status = 'pending' AND m.available_at <= now()
       FOR UPDATE OF m FOR SHARE OF c`,
      [id],
    );
    // Worker khác đã lấy, hoặc đang chờ thử lại.
    if (!rows[0]) return null;
    const { hotelId, contactId, phoneEncrypted } = rows[0];

    const state = await bookingState(tx, bookingId);
    let reason = skipReason(state);
    if (!reason && !phoneEncrypted) reason = 'contact_removed';
    if (!reason && !state.hotelCode) reason = 'hotel_code_missing';
    if (!reason) reason = await this.checkDailyLimit(tx, hotelId);
    if (reason === 'daily_limit') {
      this.logger.warn(`Khach san ${hotelId} het han muc tin trong ngay`);
      onDailyLimit(hotelId);
    }
    if (reason) {
      await tx.query(
        `UPDATE alert_messages
         SET status = 'skipped', error_code = $2, finished_at = clock_timestamp()
         WHERE id = $1`,
        [id, reason],
      );
      return null;
    }

    const { rows: claimed } = await tx.query<{ attempts: number }>(
      `UPDATE alert_messages
       SET status = 'sending', attempts = attempts + 1, sending_at = clock_timestamp(),
         provider = $2
       WHERE id = $1 RETURNING attempts`,
      [id, provider.name],
    );
    return {
      id,
      hotelId,
      contactId,
      attempts: claimed[0].attempts,
      phoneEncrypted: phoneEncrypted!,
      // Đúng ba giá trị, không lấy cả dòng booking: không thể lỡ đưa biệt danh vào tin.
      params: {
        hotelCode: state.hotelCode!,
        bookingCode: state.bookingCode,
        waitingSince: state.waitingSince,
      },
    };
  }

  /**
   * Khoá dòng cấu hình khách sạn khi đếm, nên nhiều worker không vượt hạn mức. Tin đang gửi
   * và chưa rõ kết quả cũng tính, vì có thể đã tốn tiền. Ngày theo múi giờ khách sạn.
   */
  private async checkDailyLimit(
    tx: pg.PoolClient,
    hotelId: string,
  ): Promise<'disabled' | 'daily_limit' | null> {
    const { rows: settings } = await tx.query<{
      enabled: boolean;
      limit: number;
      timezone: string;
    }>(
      `SELECT s.enabled_at IS NOT NULL AS enabled,
         coalesce(s.daily_limit, $2) AS "limit", h.timezone
       FROM hotel_alert_settings s JOIN hotels h ON h.id = s.hotel_id
       WHERE s.hotel_id = $1 FOR UPDATE OF s`,
      [hotelId, this.config.dailyLimit],
    );
    // Kiểm lại trên dòng đã khoá: quầy vừa bấm Tắt (PATCH đã commit sau lúc đọc trạng thái
    // đơn) thì không gửi thêm tin nào.
    if (!settings[0]?.enabled) return 'disabled';
    // Phải là câu lệnh riêng, SAU khi đã khoá: câu lệnh mới mới thấy tin worker khác vừa
    // chuyển sang `sending`. Đếm chung một câu với khoá thì vẫn dùng ảnh chụp cũ.
    const { rows } = await tx.query<{ used: number }>(USED_TODAY_SQL, [
      hotelId,
      settings[0].timezone,
    ]);
    return rows[0].used < settings[0].limit ? null : 'daily_limit';
  }

  private reportDailyLimit(hotelId: string): void {
    try {
      this.limitListener?.(hotelId);
    } catch (error) {
      this.logger.error(`Khong bao duoc het han muc: ${errorCode(error)}`);
    }
  }

  /** Gọi nhà cung cấp ngoài transaction, có hạn chờ. Ném lỗi hay hết giờ đều là `unknown`. */
  private async call(
    provider: AlertProvider,
    message: AlertMessage,
  ): Promise<SendResult> {
    // Chỉ hạn chờ: tắt máy giữa lúc đang gọi thì vẫn chờ kết quả (onModuleDestroy chờ vòng
    // chạy xong), không cắt ngang để biến tin đáng lẽ `accepted` thành `unknown`.
    const signal = AbortSignal.timeout(this.config.sendTimeoutMs);
    // Nhà cung cấp có thể lờ signal đi, nên vẫn phải tự dừng chờ.
    const timedOut = new Promise<never>((_, reject) => {
      signal.addEventListener('abort', () => reject(signal.reason as Error), {
        once: true,
      });
    });
    try {
      const result = await Promise.race([
        (async () => provider.send(message, signal))(),
        timedOut,
      ]);
      return validResult(result);
    } catch {
      return {
        outcome: 'unknown',
        code: signal.aborted ? 'timeout' : 'provider_error',
      };
    }
  }

  /** Chỉ ghi nếu tin còn `sending` đúng lần thử này (chưa bị coi là worker chết). */
  private async finish(job: SendJob, result: SendResult): Promise<void> {
    const where = `WHERE id = $1 AND status = 'sending' AND attempts = $2`;
    const key = [job.id, job.attempts];
    if (result.outcome === 'accepted') {
      await this.db.query(
        `UPDATE alert_messages SET status = 'accepted', finished_at = clock_timestamp(),
           provider_message_id = $3, cost_vnd = $4, error_code = NULL ${where}`,
        [
          ...key,
          cleanMessageId(result.providerMessageId),
          result.costVnd ?? null,
        ],
      );
      return;
    }
    const code = cleanCode(result.code);
    if (
      result.outcome === 'rejected' &&
      result.retryable &&
      job.attempts <= this.config.maxRetries
    ) {
      // Chắc chắn chưa gửi: về pending, lần sau vẫn kiểm tra lại đơn và hạn mức.
      await this.db.query(
        `UPDATE alert_messages SET status = 'pending', error_code = $3,
           available_at = now() + make_interval(secs => $4) ${where}`,
        [...key, code, this.config.retryDelaySeconds],
      );
      return;
    }
    const status = result.outcome === 'unknown' ? 'unknown' : 'failed';
    // Chỉ ID tin, mã lỗi, số lần thử. Không số điện thoại, nội dung hay phản hồi gốc.
    this.logger.warn(
      `Tin #${job.id} ${status} sau ${job.attempts} lan: ${code}`,
    );
    await this.db.query(
      `UPDATE alert_messages SET status = $3, error_code = $4,
         finished_at = clock_timestamp() ${where}`,
      [...key, status, code],
    );
  }
}

/** Đọc sau khi đã khoá bookings và booking_acks, nên là trạng thái mới nhất. */
async function bookingState(
  tx: pg.PoolClient,
  bookingId: string,
): Promise<BookingState> {
  const { rows } = await tx.query<BookingState>(
    `SELECT b.status AS "bookingStatus", k.status AS "ackStatus",
       -- Q6: còn phòng chưa tới giờ ra thì vẫn nhắn, kể cả sau khi hệ thống ngừng lâu.
       EXISTS (
         SELECT 1 FROM booking_rooms r
         WHERE r.booking_id = b.id AND r.status = 'reserved' AND r.ends_at > now()
       ) AS "beforeEnd",
       coalesce(s.enabled_at <= k.waiting_since, false) AS enabled,
       h.code AS "hotelCode", b.code AS "bookingCode",
       to_char(k.waiting_since AT TIME ZONE h.timezone, 'HH24:MI') AS "waitingSince"
     FROM bookings b
     JOIN booking_acks k ON k.booking_id = b.id
     JOIN hotels h ON h.id = b.hotel_id
     LEFT JOIN hotel_alert_settings s ON s.hotel_id = b.hotel_id
     WHERE b.id = $1`,
    [bookingId],
  );
  return rows[0];
}

function skipReason(state: BookingState): SkipReason | null {
  if (state.ackStatus === 'acknowledged') return 'acknowledged';
  if (state.ackStatus !== 'waiting') return 'closed';
  if (state.bookingStatus !== 'confirmed') return 'booking_inactive';
  if (!state.beforeEnd) return 'stay_ended';
  // Tắt, hoặc đơn bắt đầu chờ trước lúc bật.
  if (!state.enabled) return 'disabled';
  return null;
}

/** Nhà cung cấp trả kết quả lạ thì coi như không biết tin đã đi chưa. */
function validResult(result: unknown): SendResult {
  const r = result as Partial<Record<string, unknown>> | null;
  if (r?.outcome === 'accepted') {
    return {
      outcome: 'accepted',
      providerMessageId:
        typeof r.providerMessageId === 'string'
          ? r.providerMessageId
          : undefined,
      costVnd:
        Number.isSafeInteger(r.costVnd) && (r.costVnd as number) >= 0
          ? (r.costVnd as number)
          : undefined,
    };
  }
  if (r?.outcome === 'rejected' && typeof r.retryable === 'boolean') {
    return {
      outcome: 'rejected',
      code: String(r.code),
      retryable: r.retryable,
    };
  }
  if (r?.outcome === 'unknown')
    return { outcome: 'unknown', code: String(r.code) };
  return { outcome: 'unknown', code: 'bad_result' };
}

/**
 * Mã lỗi của nhà cung cấp đi vào database và log, nên chỉ nhận mã ngắn đúng dạng và không
 * có dãy số dài: phản hồi gốc có thể nhắc lại số điện thoại hay nội dung tin.
 */
function cleanCode(code: string): string {
  const lower = code.trim().toLowerCase();
  if (
    !/^[a-z0-9_.:-]{1,40}$/.test(lower) ||
    /[0-9]{6,}/.test(lower) ||
    // Số điện thoại viết có dấu ngăn (0901-234-567) cũng không được lọt.
    /[0-9]{9,}/.test(lower.replace(/[_.:-]/g, ''))
  ) {
    return 'unrecognized';
  }
  return lower;
}

/**
 * Ngày 20260824, 2026-08-24, có thể kèm giờ 08:45:10. Giờ viết liền (084510) không tính vào:
 * "090123-4567" sau ngày có thể là số điện thoại. Hai dấu ngăn phải giống nhau, nếu không
 * "2026-0901-234-567" bị coi là ngày và lọt số.
 */
const DATE_STAMP =
  String.raw`20[0-9]{2}(?<dateSep>[-/.]?)(?:0[1-9]|1[0-2])\k<dateSep>(?:0[1-9]|[12][0-9]|3[01])` +
  String.raw`(?:[T\s_-](?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?!:?[0-9]))?`;

/**
 * Số Việt Nam: đầu +84, 84, 0084 (có thể thừa số 0 như "+84 (0)28") hoặc 0, rồi 10 chữ số
 * bắt đầu bằng 2 (máy bàn) hoặc 9 chữ số bắt đầu bằng 3, 5, 7, 8, 9 (di động); giữa các chữ
 * số có thể có dấu ngăn, ngoặc. Máy bàn thiếu một chữ số (2 + 8 số) cũng che. Đầu 0, 1, 4, 6
 * không phải số đang dùng nên giữ lại. Thử máy bàn trước để không sót chữ số cuối đứng sau
 * dấu ngăn; thà che thừa còn hơn lọt.
 * Nhóm 1 là ngày giờ, phải giữ nguyên: không bắt trước thì "08-24 08:45:10" trong
 * "2026-08-24 08:45:10" trông như số điện thoại, hoặc ghép vào số đứng sau làm lọt phần đuôi.
 */
function vnPhone(separators: string): RegExp {
  const sep = `[${separators}]{0,3}`;
  return new RegExp(
    String.raw`(?<![0-9])(?:(${DATE_STAMP})|(?:(?:\+84|0084|84)(?:${sep}0)?|0)` +
      String.raw`(?:${sep}2(?:${sep}[0-9]){9}|${sep}[235789](?:${sep}[0-9]){8}))(?![0-9])`,
    'g',
  );
}

/**
 * Che hai lượt: dấu ngăn hay gặp trước, rồi thêm , | + và gạch ngang dài. Gộp một lượt thì
 * dãy số đứng trước dấu phẩy (vd. giờ gửi) ghép vào đầu số điện thoại, làm lọt phần đuôi.
 */
const VN_PHONE_PASSES = [
  vnPhone(String.raw`\s.:/_()-`),
  vnPhone(String.raw`\s.:/_(),|+\u2010-\u2015\u2212-`),
];

/**
 * Mã tin của nhà cung cấp có thể nhắc lại số nhận tin: che số Việt Nam (xem vnPhone).
 * Dãy số khác thì giữ để còn đối soát.
 * Cắt thô trước để regex không chạy trên chuỗi quá dài; 2000 đủ rộng để số bị cắt dở ở đó
 * không lọt vào 200 ký tự được lưu. Che trước khi cắt 200, để số ở chỗ cắt không lọt một phần.
 */
function cleanMessageId(id: string | undefined): string | null {
  if (id === undefined) return null;
  return VN_PHONE_PASSES.reduce(
    (text, phone) =>
      text.replace(phone, (_match, stamp?: string) => stamp ?? '[sdt]'),
    id.slice(0, 2000),
  ).slice(0, 200);
}

function sleep(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    if (signal.aborted) return resolve();
    const done = () => {
      clearTimeout(timer);
      signal.removeEventListener('abort', done);
      resolve();
    };
    const timer = setTimeout(done, ms);
    signal.addEventListener('abort', done, { once: true });
  });
}

function errorCode(error: unknown): string {
  if (!(error instanceof Error)) return 'khong ro';
  const { code } = error as Error & { code?: unknown };
  return typeof code === 'string' ? `${error.name} ${code}` : error.name;
}
