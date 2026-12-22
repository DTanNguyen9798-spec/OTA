import { Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';

const POLL_MS = 1_000;
const BATCH_SIZE = 50;
const HANDLER_TIMEOUT_MS = 5_000;
// Một lần gửi bị treo chỉ giữ chân một vòng, các vòng khác vẫn gửi đơn mới ngay.
const LOOPS = 4;
// Phải dài hơn HANDLER_TIMEOUT_MS, nếu không worker khác nhận lại việc đang gửi dở.
const LEASE_SECONDS = 30;
// Dịch vụ ngoài hồi phục thì đơn tới lễ tân sau khoảng chừng này. 'confirmed' còn phải chờ
// 'held' thử lại xong, nên để dài là lễ tân nhận đơn trễ.
const MAX_RETRY_SECONDS = 5;

export interface OutboxEvent {
  /** Không đổi giữa các lần gửi lại: dùng để bỏ qua sự kiện đã xử lý. */
  id: string;
  type:
    | 'booking.held'
    | 'booking.confirmed'
    | 'booking.cancelled'
    | 'booking.expired'
    | 'booking.acknowledged'
    | 'booking.checked_in'
    | 'booking.checked_out'
    | 'booking.room_moved';
  hotelId: string;
  bookingId: string;
  createdAt: Date;
}

/**
 * Báo lỗi (throw) thì sự kiện được gửi lại. Một sự kiện có thể đến hơn một lần, và có thể
 * đến rất trễ sau khi hệ thống gián đoạn: hãy xem `createdAt` trước khi làm phiền lễ tân.
 * Phải truyền `signal` xuống request: request quá hạn mà vẫn chạy ngầm có thể tới nơi sau
 * sự kiện kế tiếp của cùng booking.
 */
export type OutboxHandler = (
  event: OutboxEvent,
  signal: AbortSignal,
) => Promise<void>;

/**
 * Đẩy sự kiện trong `outbox_events` cho một handler. Chạy được nhiều tiến trình cùng lúc.
 * Sự kiện của cùng một booking được gửi lần lượt theo thứ tự; khác booking thì không đảm bảo.
 * Không bỏ cuộc khi gửi lỗi, vì mất sự kiện là lễ tân mất đơn.
 */
@Injectable()
export class OutboxWorker implements OnModuleDestroy {
  private readonly logger = new Logger(OutboxWorker.name);
  private readonly stopping = new AbortController();
  private loop?: Promise<unknown>;

  constructor(private readonly db: DatabaseService) {}

  /** Chưa gọi thì sự kiện chỉ nằm chờ trong bảng, không mất. */
  start(handler: OutboxHandler): void {
    if (this.loop) throw new Error('OutboxWorker da chay');
    this.loop = Promise.all(
      Array.from({ length: LOOPS }, () => this.run(handler)),
    );
  }

  async onModuleDestroy(): Promise<void> {
    this.stopping.abort();
    await this.loop;
  }

  /** Gửi một đợt. Trả về số sự kiện đã nhận, kể cả gửi lỗi. */
  async deliverBatch(handler: OutboxHandler): Promise<number> {
    const events = await this.claim();
    const results = await Promise.allSettled(
      events.map((event) => this.deliver(event, handler)),
    );
    // Lỗi ở đây là lỗi database, không phải lỗi handler: hết hạn giữ thì việc tự được nhận lại.
    const failed = results.find((r) => r.status === 'rejected');
    if (failed) throw failed.reason;
    return events.length;
  }

  private async run(handler: OutboxHandler): Promise<void> {
    const { signal } = this.stopping;
    while (!signal.aborted) {
      let claimed = 0;
      try {
        claimed = await this.deliverBatch(handler);
      } catch (error) {
        this.logger.error(`Khong doc duoc outbox: ${errorCode(error)}`);
      }
      if (claimed === 0) await sleep(POLL_MS, signal);
    }
  }

  private claim(): Promise<ClaimedEvent[]> {
    // Không giữ transaction trong lúc gửi: chỉ dời available_at để worker khác tránh ra.
    // Mỗi booking chỉ lấy sự kiện cũ nhất, nên sự kiện sau không thể vượt sự kiện trước.
    return this.db.query<ClaimedEvent>(
      `WITH next AS MATERIALIZED (
         SELECT id FROM outbox_events e
         WHERE available_at <= now() AND NOT EXISTS (
           SELECT 1 FROM outbox_events earlier
           WHERE earlier.booking_id = e.booking_id AND earlier.id < e.id
         )
         ORDER BY id LIMIT $1
         FOR UPDATE SKIP LOCKED
       )
       UPDATE outbox_events e
       SET attempts = attempts + 1, available_at = now() + make_interval(secs => $2)
       FROM next WHERE e.id = next.id
       RETURNING e.id, type, hotel_id AS "hotelId", booking_id AS "bookingId",
         created_at AS "createdAt", attempts`,
      [BATCH_SIZE, LEASE_SECONDS],
    );
  }

  private async deliver(
    { attempts, ...event }: ClaimedEvent,
    handler: OutboxHandler,
  ): Promise<void> {
    try {
      await withTimeout((signal) => handler(event, signal));
    } catch (error) {
      const delay = retryDelaySeconds(attempts);
      // Không ghi error.message: lỗi của dịch vụ ngoài có thể chứa thông tin khách.
      this.logger.warn(
        `Gui ${event.type} #${event.id} loi lan ${attempts}: ${errorCode(error)}, thu lai sau ${delay}s`,
      );
      await this.db.query(
        `UPDATE outbox_events SET available_at = now() + make_interval(secs => $3)
         WHERE id = $1 AND attempts = $2`,
        [event.id, attempts, delay],
      );
      return;
    }
    // Khớp attempts: nếu đã quá hạn giữ và worker khác nhận lại thì để worker đó quyết định.
    await this.db.query(
      'DELETE FROM outbox_events WHERE id = $1 AND attempts = $2',
      [event.id, attempts],
    );
  }
}

type ClaimedEvent = OutboxEvent & { attempts: number };

/** Lùi giờ gửi lại: 2, 4 rồi dừng ở MAX_RETRY_SECONDS giây. */
export function retryDelaySeconds(attempts: number): number {
  return Math.min(2 ** Math.min(attempts, 10), MAX_RETRY_SECONDS);
}

export async function withTimeout(
  work: (signal: AbortSignal) => Promise<void>,
  ms = HANDLER_TIMEOUT_MS,
): Promise<void> {
  const signal = AbortSignal.timeout(ms);
  // Handler có thể lờ signal đi, nên vẫn phải tự dừng chờ.
  const timedOut = new Promise<never>((_, reject) => {
    signal.addEventListener('abort', () => reject(signal.reason as Error), {
      once: true,
    });
  });
  // Bọc async: handler ném lỗi đồng bộ thì timedOut vẫn có người bắt, không sập tiến trình.
  await Promise.race([(async () => work(signal))(), timedOut]);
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

export function errorCode(error: unknown): string {
  if (!(error instanceof Error)) return 'khong ro';
  const { code } = error as Error & { code?: unknown };
  return typeof code === 'string' ? `${error.name} ${code}` : error.name;
}
