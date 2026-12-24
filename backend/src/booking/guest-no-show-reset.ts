import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { z } from 'zod';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { codeSchema } from '../staff/staff.schemas.js';
import {
  NO_SHOW_COUNT,
  type NoShowLimit,
  readNoShowLimit,
} from './guest-no-show.js';

/**
 * Quản trị hệ thống chọn máy bằng mã khách sạn + mã đơn (`bookings.code`) của một đơn từ
 * app; không nhận mã máy hay id đơn từ client. Cần mã khách sạn vì mã đơn chỉ duy nhất
 * trong một khách sạn (`bookings_code_key` trên `(hotel_id, code)`).
 */
export const unblockGuestDeviceSchema = z.strictObject({
  hotelCode: codeSchema,
  bookingCode: z
    .string()
    .trim()
    .toUpperCase()
    .regex(/^[A-HJKMNP-Z2-9]{6}$/, 'Mã đơn gồm 6 chữ cái hoặc số'),
});
export type UnblockGuestDevice = z.infer<typeof unblockGuestDeviceSchema>;

export interface NoShowResetResult {
  bookingId: string;
  /** Số lượt không đến đang bị đếm ngay trước khi xoá nợ. */
  noShows: number;
  resetAt: Date;
}

const bookingNotFound = () =>
  new NotFoundException({
    statusCode: 404,
    message: 'Không tìm thấy đơn',
    errorCode: 'booking_not_found',
  });
const notGuestAppBooking = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Đơn này không đặt từ app Khách nên không gắn với máy nào',
    errorCode: 'not_guest_app_booking',
  });

/**
 * Mở tay máy bị chặn vì không đến (câu 62, TL: A, 21/12/2026) = xoá nợ: dời mốc của máy về
 * bây giờ, lượt `no_show` có giờ hẹn từ mốc trở về trước không còn được đếm
 * (`NO_SHOW_COUNT`); tái phạm sau mốc vẫn bị chặn. Không sửa lượt `no_show` nào nên tiền
 * và báo cáo không đổi. Máy chưa bị chặn thì vẫn ghi mốc (không làm hại).
 */
@Injectable()
export class GuestNoShowResetService {
  private readonly noShowLimit: NoShowLimit = readNoShowLimit(process.env);

  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  reset(
    admin: PlatformAdmin,
    { hotelCode, bookingCode }: UnblockGuestDevice,
  ): Promise<NoShowResetResult> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, admin);
      const { rows } = await tx.query<{ id: string; device: Buffer | null }>(
        `SELECT b.id, b.device_hash AS device
         FROM bookings b JOIN hotels h ON h.id = b.hotel_id
         WHERE h.code = $1 AND b.code = $2`,
        [hotelCode, bookingCode],
      );
      if (rows.length === 0) throw bookingNotFound();
      const { id, device } = rows[0];
      if (!device) throw notGuestAppBooking();
      // Cùng khoá theo máy với giữ chỗ (guest-booking.service.ts): lần giữ chỗ đang chạy
      // xong trước, lần sau thấy mốc mới. Không khoá `bookings` nên không đảo thứ tự khoá.
      await tx.query(
        `SELECT pg_advisory_xact_lock(hashtextextended(encode($1, 'hex'), 0))`,
        [device],
      );
      // Số lượt đang bị đếm (đúng câu đếm lúc giữ chỗ), tính trước khi dời mốc.
      const { rows: counted } = await tx.query<{ n: number }>(NO_SHOW_COUNT, [
        device,
        this.noShowLimit.days,
      ]);
      const noShows = counted[0]?.n ?? 0;
      const { rows: saved } = await tx.query<{ resetAt: Date }>(
        `INSERT INTO guest_no_show_resets (device_hash, reset_at, reset_by)
         VALUES ($1, clock_timestamp(), $2)
         ON CONFLICT (device_hash) DO UPDATE
           SET reset_at = EXCLUDED.reset_at, reset_by = EXCLUDED.reset_by
         RETURNING reset_at AS "resetAt"`,
        [device, admin.id],
      );
      // Chỉ id/mã đơn và số lượt: không ghi mã máy, biệt danh, tên hay số điện thoại khách.
      await this.platformAudit.record(tx, {
        actorId: admin.id,
        action: 'guest_device.no_show_reset',
        target: { type: 'booking', id },
        details: { bookingCode, noShows },
      });
      return { bookingId: id, noShows, resetAt: saved[0].resetAt };
    });
  }
}
