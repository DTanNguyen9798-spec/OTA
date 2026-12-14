import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';

export const HOLD_MINUTES = 10;

export const STAY_TYPES = ['hour', 'night', 'day'] as const;
export type StayType = (typeof STAY_TYPES)[number];
export type BookingStatus = 'held' | 'confirmed' | 'cancelled' | 'expired';

/** Người thao tác, lấy từ phiên đăng nhập. Nhật ký ghi theo người này. */
export interface BookingActor {
  hotelId: string;
  staffId: string;
}

export interface BookingState {
  bookingId: string;
  status: BookingStatus;
}

export interface RoomRequest {
  roomTypeId: string;
  stayType: StayType;
  startsAt: Date;
  endsAt: Date;
}

export interface HoldRequest {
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
  booking_rooms_no_overlap: 'Phòng đã có khách trong khung giờ này',
  booking_rooms_one_guest_in_room: 'Phòng đang có khách chưa trả',
  booking_rooms_room_active: 'Phòng đang ngừng hoạt động',
  booking_rooms_check_in_before_end:
    'Đã quá giờ ra, hãy gia hạn trước khi nhận phòng',
};
const BAD_REQUESTS: Record<string, string> = {
  bookings_nickname_no_phone: 'Biệt danh không được chứa số điện thoại',
  booking_rooms_max_length: 'Thời gian ở quá dài, hãy kiểm tra lại ngày',
  booking_rooms_check_in_not_too_early:
    'Giờ nhận phòng quá sớm so với giờ đặt, hãy kiểm tra lại ngày',
};
const FOREIGN_KEY_VIOLATION = '23503';

/**
 * Số phòng trống do trigger trong PostgreSQL giữ đúng; service không tự cộng trừ.
 * Mỗi thao tác ghi nhật ký trong cùng transaction; nhật ký không có biệt danh khách.
 */
@Injectable()
export class BookingService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  /** Số phòng còn bán được của từng hạng trong SUỐT khoảng giờ. */
  async findAvailability(
    hotelId: string,
    startsAt: Date,
    endsAt: Date,
  ): Promise<RoomTypeAvailability[]> {
    this.checkPeriod(startsAt, endsAt);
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
    actor: BookingActor,
    request: HoldRequest,
  ): Promise<{ bookingId: string; holdExpiresAt: Date }> {
    if (request.rooms.length === 0) {
      throw new BadRequestException('Booking phải có ít nhất một phòng');
    }
    for (const room of request.rooms) {
      this.checkPeriod(room.startsAt, room.endsAt);
    }
    await this.releaseExpiredHolds(actor.hotelId);

    // Thứ tự cố định giúp các đơn nhiều phòng không khoá chéo nhau.
    const rooms = request.rooms.toSorted(
      (a, b) =>
        a.roomTypeId.localeCompare(b.roomTypeId) ||
        a.startsAt.getTime() - b.startsAt.getTime(),
    );

    return this.translateErrors(() =>
      this.db.transaction(async (tx) => {
        const { rows } = await tx.query<{
          bookingId: string;
          holdExpiresAt: Date;
        }>(
          `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, hold_expires_at)
           VALUES ($1, $2, $3, 'held', now() + make_interval(mins => $4))
           RETURNING id AS "bookingId", hold_expires_at AS "holdExpiresAt"`,
          [
            actor.hotelId,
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
              actor.hotelId,
              rows[0].bookingId,
              room.roomTypeId,
              room.stayType,
              room.startsAt,
              room.endsAt,
            ],
          );
        }
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.held',
          target: { type: 'booking', id: rows[0].bookingId },
          details: { channel: request.channelCode, rooms: rooms.length },
        });
        return rows[0];
      }),
    );
  }

  /** Gọi lại nhiều lần vẫn an toàn: booking đã xác nhận thì coi như thành công. */
  async confirm(actor: BookingActor, bookingId: string): Promise<BookingState> {
    return this.translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status === 'confirmed') {
          return { bookingId, status: booking.status };
        }
        if (booking.status !== 'held' || booking.overdue) {
          throw new ConflictException('Đã hết thời gian giữ chỗ');
        }
        await this.setStatus(tx, bookingId, 'confirmed');
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.confirmed',
          target: { type: 'booking', id: bookingId },
        });
        return { bookingId, status: 'confirmed' };
      }),
    );
  }

  /** Huỷ và nhả mọi phòng. Gọi lại thì không đổi gì, trả về trạng thái đang có. */
  async cancel(actor: BookingActor, bookingId: string): Promise<BookingState> {
    return this.translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status === 'cancelled' || booking.status === 'expired') {
          return { bookingId, status: booking.status };
        }
        await this.setStatus(tx, bookingId, 'cancelled');
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.cancelled',
          target: { type: 'booking', id: bookingId },
          details: { fromStatus: booking.status },
        });
        return { bookingId, status: 'cancelled' };
      }),
    );
  }

  /**
   * Chuyển khách đang ở sang phòng khác: đóng lượt cũ, mở lượt mới từ bây giờ tới
   * giờ ra đã hẹn. Phòng mới không trống thì khách vẫn ở nguyên phòng cũ.
   */
  async moveGuest(
    actor: BookingActor,
    bookingRoomId: string,
    newRoomId: string,
  ): Promise<{ bookingRoomId: string }> {
    return this.translateErrors(() =>
      this.db.transaction(async (tx) => {
        const { rows: found } = await tx.query<{ bookingId: string }>(
          `SELECT booking_id AS "bookingId" FROM booking_rooms WHERE id = $1 AND hotel_id = $2`,
          [bookingRoomId, actor.hotelId],
        );
        if (found.length === 0) {
          throw new NotFoundException('Không tìm thấy lượt ở');
        }
        // Luôn khoá booking trước, lượt ở sau: cùng thứ tự với xác nhận và huỷ.
        const { bookingId } = found[0];
        await this.lockBooking(tx, actor.hotelId, bookingId);
        await tx.query('SELECT 1 FROM booking_rooms WHERE id = $1 FOR UPDATE', [
          bookingRoomId,
        ]);
        // Rồi tới các hạng liên quan (phòng cũ, phòng mới, hạng đã bán) theo thứ tự id.
        // Nhờ vậy các lần chuyển phòng đụng nhau thì xếp hàng chờ, không deadlock.
        await tx.query(
          `SELECT 1 FROM room_types WHERE id IN (
             SELECT br.room_type_id FROM booking_rooms br WHERE br.id = $1
             UNION
             SELECT r.room_type_id FROM rooms r
             WHERE r.id = $2
                OR r.id = (SELECT br.room_id FROM booking_rooms br WHERE br.id = $1)
           )
           ORDER BY id FOR NO KEY UPDATE`,
          [bookingRoomId, newRoomId],
        );

        const { rows: closed } = await tx.query<{
          overdue: boolean;
          roomId: string;
        }>(
          `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = now()
           WHERE id = $1 AND status = 'checked_in' AND room_id <> $2
           RETURNING ends_at <= now() AS overdue, room_id AS "roomId"`,
          [bookingRoomId, newRoomId],
        );
        if (closed.length === 0) {
          throw new ConflictException(
            'Chỉ chuyển được khách đang ở, sang một phòng khác',
          );
        }
        if (closed[0].overdue) {
          throw new ConflictException(
            'Khách đã quá giờ ra, hãy gia hạn trước khi chuyển phòng',
          );
        }

        const { rows: opened } = await tx.query<{ bookingRoomId: string }>(
          `INSERT INTO booking_rooms
             (hotel_id, booking_id, room_type_id, room_id, moved_from_id, stay_type, starts_at, ends_at)
           SELECT hotel_id, booking_id, room_type_id, $2, id, stay_type, now(), ends_at
           FROM booking_rooms WHERE id = $1
           RETURNING id AS "bookingRoomId"`,
          [bookingRoomId, newRoomId],
        );
        await tx.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = now() WHERE id = $1`,
          [opened[0].bookingRoomId],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.guest_moved',
          target: { type: 'booking', id: bookingId },
          details: {
            fromBookingRoomId: bookingRoomId,
            toBookingRoomId: opened[0].bookingRoomId,
            fromRoomId: closed[0].roomId,
            toRoomId: newRoomId,
          },
        });
        return opened[0];
      }),
    );
  }

  /** Nhả các giữ chỗ quá 10 phút. Trả về số booking đã nhả. */
  async releaseExpiredHolds(hotelId: string): Promise<number> {
    // SKIP LOCKED: booking đang được xác nhận ở nơi khác thì bỏ qua, không chờ.
    const { rowCount } = await this.db.transaction((tx) =>
      tx.query(
        `UPDATE bookings SET status = 'expired'
       WHERE id IN (
         SELECT id FROM bookings
         WHERE hotel_id = $1 AND status = 'held' AND hold_expires_at <= now()
         FOR UPDATE SKIP LOCKED
       )`,
        [hotelId],
      ),
    );
    return rowCount ?? 0;
  }

  private checkPeriod(startsAt: Date, endsAt: Date): void {
    // So sánh với NaN luôn sai, nên ngày không hợp lệ cũng bị chặn ở đây.
    if (!(endsAt.getTime() > startsAt.getTime())) {
      throw new BadRequestException('Giờ ra phải sau giờ vào');
    }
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

  private async translateErrors<T>(work: () => Promise<T>): Promise<T> {
    try {
      return await work();
    } catch (error) {
      if (!(error instanceof pg.DatabaseError)) throw error;
      const constraint = error.constraint ?? '';
      if (CONFLICTS[constraint]) {
        throw new ConflictException(CONFLICTS[constraint], { cause: error });
      }
      if (BAD_REQUESTS[constraint]) {
        throw new BadRequestException(BAD_REQUESTS[constraint], {
          cause: error,
        });
      }
      if (error.code === FOREIGN_KEY_VIOLATION) {
        throw new BadRequestException(
          'Khách sạn, kênh, hạng phòng hoặc phòng không tồn tại',
          { cause: error },
        );
      }
      throw error;
    }
  }
}
