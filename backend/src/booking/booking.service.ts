import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';

export const HOLD_MINUTES = 10;

export type StayType = 'hour' | 'night' | 'day';
export type BookingStatus = 'held' | 'confirmed' | 'cancelled' | 'expired';

export interface RoomRequest {
  roomTypeId: string;
  stayType: StayType;
  startsAt: Date;
  endsAt: Date;
}

export interface HoldRequest {
  hotelId: string;
  channelCode: string;
  guestNickname?: string;
  rooms: RoomRequest[];
}

export interface RoomTypeAvailability {
  roomTypeId: string;
  code: string;
  name: string;
  available: number;
}

// Ràng buộc trong database -> thông báo cho người dùng.
const CONFLICTS: Record<string, string> = {
  room_availability_capacity: 'Hạng phòng đã hết trong khung giờ này',
  bookings_cancel_after_check_in: 'Khách đã nhận phòng, không thể huỷ booking',
  bookings_status_transition: 'Booking không còn ở trạng thái cho phép',
};

/**
 * Số phòng trống do trigger trong PostgreSQL giữ đúng; service không tự cộng trừ.
 * Chưa có controller: chờ phân quyền nhân viên trước khi mở ra HTTP.
 */
@Injectable()
export class BookingService {
  constructor(private readonly db: DatabaseService) {}

  /** Số phòng còn bán được của từng hạng trong SUỐT khoảng giờ. */
  async findAvailability(
    hotelId: string,
    startsAt: Date,
    endsAt: Date,
  ): Promise<RoomTypeAvailability[]> {
    await this.releaseExpiredHolds(hotelId);
    return this.db.query<RoomTypeAvailability>(
      // Cộng thêm phút dọn để kết quả khớp với lúc giữ chỗ thật.
      `SELECT rt.id AS "roomTypeId", rt.code, rt.name,
         GREATEST(0, LEAST(
           (SELECT count(*) FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active),
           (SELECT min(a.total_rooms - a.booked - a.held - a.blocked)
              FROM room_availability a
             WHERE a.room_type_id = rt.id
               AND a.block_start IN (SELECT blocks_of(tstzrange(
                 $2, $3::timestamptz + make_interval(mins => h.cleaning_minutes))))
           )
         ))::int AS available
       FROM room_types rt JOIN hotels h ON h.id = rt.hotel_id
       WHERE rt.hotel_id = $1
       ORDER BY rt.sort_order, rt.code`,
      [hotelId, startsAt, endsAt],
    );
  }

  /** Giữ chỗ 10 phút. Không đủ phòng cho bất kỳ dòng nào thì không giữ dòng nào. */
  async hold(
    request: HoldRequest,
  ): Promise<{ bookingId: string; holdExpiresAt: Date }> {
    if (request.rooms.length === 0) {
      throw new ConflictException('Booking phải có ít nhất một phòng');
    }
    await this.releaseExpiredHolds(request.hotelId);

    // Thứ tự cố định giúp các đơn nhiều phòng không khoá chéo nhau.
    const rooms = request.rooms.toSorted(
      (a, b) =>
        a.roomTypeId.localeCompare(b.roomTypeId) ||
        a.startsAt.getTime() - b.startsAt.getTime(),
    );

    return this.translateConflicts(() =>
      this.db.transaction(async (tx) => {
        const { rows } = await tx.query<{
          bookingId: string;
          holdExpiresAt: Date;
        }>(
          `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, hold_expires_at)
           VALUES ($1, $2, $3, 'held', now() + make_interval(mins => $4))
           RETURNING id AS "bookingId", hold_expires_at AS "holdExpiresAt"`,
          [
            request.hotelId,
            request.channelCode,
            request.guestNickname ?? null,
            HOLD_MINUTES,
          ],
        );
        for (const room of rooms) {
          await tx.query(
            `INSERT INTO booking_rooms
               (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
             VALUES ($1, $2, $3, $4, $5, $6)`,
            [
              request.hotelId,
              rows[0].bookingId,
              room.roomTypeId,
              room.stayType,
              room.startsAt,
              room.endsAt,
            ],
          );
        }
        return rows[0];
      }),
    );
  }

  /** Gọi lại nhiều lần vẫn an toàn: booking đã xác nhận thì coi như thành công. */
  async confirm(hotelId: string, bookingId: string): Promise<void> {
    await this.translateConflicts(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, hotelId, bookingId);
        if (booking.status === 'confirmed') return;
        if (booking.status !== 'held' || booking.overdue) {
          throw new ConflictException('Đã hết thời gian giữ chỗ');
        }
        await this.setStatus(tx, bookingId, 'confirmed');
      }),
    );
  }

  /** Huỷ và nhả mọi phòng. Gọi lại nhiều lần vẫn an toàn. */
  async cancel(hotelId: string, bookingId: string): Promise<void> {
    await this.translateConflicts(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, hotelId, bookingId);
        if (booking.status === 'cancelled' || booking.status === 'expired') {
          return;
        }
        await this.setStatus(tx, bookingId, 'cancelled');
      }),
    );
  }

  /** Nhả các giữ chỗ quá 10 phút. Trả về số booking đã nhả. */
  async releaseExpiredHolds(hotelId: string): Promise<number> {
    // SKIP LOCKED: booking đang được xác nhận ở nơi khác thì bỏ qua, không chờ.
    const released = await this.db.query(
      `UPDATE bookings SET status = 'expired'
       WHERE id IN (
         SELECT id FROM bookings
         WHERE hotel_id = $1 AND status = 'held' AND hold_expires_at <= now()
         FOR UPDATE SKIP LOCKED
       )
       RETURNING id`,
      [hotelId],
    );
    return released.length;
  }

  private async lockBooking(
    tx: pg.PoolClient,
    hotelId: string,
    bookingId: string,
  ): Promise<{ status: BookingStatus; overdue: boolean }> {
    const { rows } = await tx.query<{
      status: BookingStatus;
      overdue: boolean;
    }>(
      `SELECT status, COALESCE(hold_expires_at <= clock_timestamp(), false) AS overdue
       FROM bookings WHERE id = $1 AND hotel_id = $2 FOR UPDATE`,
      [bookingId, hotelId],
    );
    if (rows.length === 0)
      throw new NotFoundException('Không tìm thấy booking');
    return rows[0];
  }

  private async setStatus(
    tx: pg.PoolClient,
    bookingId: string,
    status: BookingStatus,
  ): Promise<void> {
    await tx.query('UPDATE bookings SET status = $2 WHERE id = $1', [
      bookingId,
      status,
    ]);
  }

  private async translateConflicts<T>(work: () => Promise<T>): Promise<T> {
    try {
      return await work();
    } catch (error) {
      const message =
        error instanceof pg.DatabaseError && error.constraint
          ? CONFLICTS[error.constraint]
          : undefined;
      if (message) throw new ConflictException(message, { cause: error });
      throw error;
    }
  }
}
