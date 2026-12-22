import {
  BeforeApplicationShutdown,
  Inject,
  Injectable,
  Logger,
} from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import { DatabaseService } from '../database/database.service.js';
import type { OutboxEvent } from '../outbox/outbox.worker.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffRole, StaffUser } from '../staff/staff.types.js';
import { PUSH_SENDER, type PushSender } from './fcm.client.js';

/** Sự kiện trễ hơn chừng này (hệ thống gián đoạn) thì không báo nữa: app mở lên tự tải lại. */
export const PUSH_MAX_AGE_MS = 10 * 60_000;
const SEND_TIMEOUT_MS = 10_000;
/** Phòng hờ: một khách sạn không có nhiều máy quầy tới vậy. */
const MAX_DEVICES = 100;

interface Device {
  token: string;
  staffId: string;
  hotelId: string;
  role: StaffRole;
  sessionId: string;
}

/**
 * Báo đơn mới qua Firebase Cloud Messaging, chạy song song với WebSocket
 * (docs/thiet-ke-nhan-don.md). Chỉ là gõ cửa thêm: lỗi thì bỏ qua, không làm outbox gửi lại
 * (gửi lại sẽ thành hai thông báo). Đơn vẫn reo khi mở app, và SMS dự phòng sau 60 giây.
 */
@Injectable()
export class PushNotifier implements BeforeApplicationShutdown {
  private readonly logger = new Logger(PushNotifier.name);
  private readonly inflight = new Set<Promise<unknown>>();

  constructor(
    private readonly db: DatabaseService,
    private readonly authorization: AuthorizationService,
    @Inject(PUSH_SENDER) private readonly sender: PushSender | null,
  ) {}

  /** Không chờ: outbox đi tiếp ngay, việc gửi chạy nền tới khi xong hoặc hết giờ. */
  dispatch(event: OutboxEvent): void {
    if (!this.sender || event.type !== 'booking.confirmed') return;
    const work = this.notify(event)
      .catch((error: unknown) =>
        this.logger.error(`Bao don qua FCM loi: ${errorName(error)}`),
      )
      .finally(() => this.inflight.delete(work));
    this.inflight.add(work);
  }

  /**
   * Chờ các lượt đang gửi xong rồi mới tắt: outbox đã xoá sự kiện nên cắt ngang là mất hẳn
   * thông báo. Dùng hook này (không phải onModuleDestroy) để chạy sau khi OutboxWorker đã
   * dừng và trước khi đóng database. Mỗi lượt gửi đã có hạn `SEND_TIMEOUT_MS`.
   */
  async beforeApplicationShutdown(): Promise<void> {
    await Promise.allSettled(this.inflight);
  }

  /** Trả số máy đã gửi được. Tách ra để test gọi thẳng. */
  async notify(event: OutboxEvent): Promise<number> {
    const sender = this.sender;
    if (!sender || event.type !== 'booking.confirmed') return 0;
    if (Date.now() - event.createdAt.getTime() > PUSH_MAX_AGE_MS) return 0;
    // Phiên đã thu hồi hoặc hết hạn thì token vô dụng: dọn luôn.
    await this.db.query(
      `DELETE FROM device_tokens d USING staff_sessions ss
       WHERE d.session_id = ss.id AND d.hotel_id = $1
         AND (ss.revoked_at IS NOT NULL OR ss.expires_at <= now())`,
      [event.hotelId],
    );
    // Chỉ đơn khách đặt còn chờ nhận (cùng điều kiện app dùng để reo): đơn quầy tự nhập,
    // đơn đã có người nhận hay đã huỷ thì không làm phiền.
    const rows = await this.db.query<Device>(
      `SELECT d.token, d.staff_id AS "staffId", d.hotel_id AS "hotelId", s.role,
         d.session_id AS "sessionId"
       FROM device_tokens d
       JOIN staff_sessions ss ON ss.id = d.session_id
       JOIN staff s ON s.id = d.staff_id
       WHERE d.hotel_id = $1 AND ss.revoked_at IS NULL AND ss.expires_at > now()
         AND s.is_active AND NOT s.must_change_password
         AND EXISTS (SELECT 1 FROM booking_acks a
           WHERE a.booking_id = $2 AND a.hotel_id = $1 AND a.status = 'waiting')
       ORDER BY d.updated_at DESC LIMIT $3`,
      [event.hotelId, event.bookingId, MAX_DEVICES],
    );
    const devices: Device[] = [];
    for (const device of rows) {
      // Cùng quyền với kênh WebSocket: kế toán không nhận đơn.
      if (
        await this.authorization.can(
          StaffPolicy,
          'operateBookings',
          user(device),
        )
      ) {
        devices.push(device);
      }
    }
    if (devices.length === 0) return 0;
    const signal = AbortSignal.timeout(SEND_TIMEOUT_MS);
    const results = await Promise.all(
      devices.map(async ({ token }) => {
        try {
          return await sender.send(
            { token, bookingId: event.bookingId },
            signal,
          );
        } catch (error) {
          return { outcome: 'failed' as const, code: errorName(error) };
        }
      }),
    );
    const invalid: string[] = [];
    let sent = 0;
    const failures = new Map<string, number>();
    results.forEach((result, index) => {
      if (result.outcome === 'sent') sent++;
      else {
        if (result.outcome === 'invalid_token')
          invalid.push(devices[index].token);
        failures.set(result.code, (failures.get(result.code) ?? 0) + 1);
      }
    });
    if (invalid.length) {
      await this.db.query(
        'DELETE FROM device_tokens WHERE token = ANY($1::text[])',
        [invalid],
      );
    }
    if (failures.size) {
      // Chỉ ghi mã lỗi và số máy, không ghi token.
      const summary = [...failures]
        .map(([code, n]) => `${code} x${n}`)
        .join(', ');
      this.logger.warn(
        `Bao don #${event.id} qua FCM: ${sent}/${devices.length} may, loi ${summary}, xoa ${invalid.length} token`,
      );
    }
    return sent;
  }
}

function user(device: Device): StaffUser {
  return {
    id: device.staffId,
    hotelId: device.hotelId,
    role: device.role,
    // Báo đơn chỉ xét vai trò; quyền duyệt riêng không liên quan.
    permissions: [],
    sessionId: device.sessionId,
    mustChangePassword: false,
    code: '',
    displayName: '',
  };
}

const errorName = (error: unknown) =>
  error instanceof Error ? error.name : 'khong ro';
