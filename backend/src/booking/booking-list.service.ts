import { Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import type { AckStaff } from './booking-ack.service.js';
import type { BookingList } from './booking.schemas.js';
import {
  BookingService,
  type BookingStatus,
  type StayStatus,
  type StayType,
} from './booking.service.js';

export type RoomState =
  'free' | 'awaiting' | 'occupied' | 'overdue' | 'inactive';

export interface StayView {
  bookingRoomId: string;
  /** Hạng đã bán. Phòng thật có thể khác hạng. */
  roomTypeId: string;
  roomTypeCode: string;
  roomId: string | null;
  roomCode: string | null;
  /** Lượt trước khi chuyển phòng; null nếu không phải lượt chuyển phòng. */
  movedFromId: string | null;
  stayType: StayType;
  status: StayStatus;
  startsAt: Date;
  endsAt: Date;
  checkedInAt: Date | null;
  checkedOutAt: Date | null;
}

export interface AckView {
  /** `closed`: đơn bị huỷ khi chưa ai nhận. */
  status: 'waiting' | 'acknowledged' | 'closed';
  waitingSince: Date;
  acknowledgedAt: Date | null;
  acknowledgedBy: AckStaff | null;
}

interface BookingInfo {
  bookingId: string;
  code: string;
  channelCode: string;
  channelName: string;
  externalCode: string | null;
  guestNickname: string | null;
  /** Chỉ đơn khách đặt trên app mới có; khách đọc mã này khi nhận phòng. */
  checkinCode: string | null;
  status: BookingStatus;
  holdExpiresAt: Date | null;
  createdAt: Date;
}
/** Đơn không có dòng chờ nhận thì `ackStatus` và các cột ack khác đều null. */
interface BookingRow extends BookingInfo {
  ackStatus: AckView['status'] | null;
  ackWaitingSince: Date;
  ackAt: Date | null;
  ackStaffId: string | null;
  ackStaffName: string;
}
export interface BookingView extends BookingInfo {
  /** null: đơn không cần bấm nhận (nhân viên tự nhập), hoặc chưa xác nhận. */
  ack: AckView | null;
  stays: StayView[];
}

export interface RoomStay {
  bookingRoomId: string;
  bookingId: string;
  bookingCode: string;
  guestNickname: string | null;
  stayType: StayType;
  startsAt: Date;
  endsAt: Date;
  checkedInAt: Date | null;
}

interface RoomInfo {
  roomId: string;
  code: string;
  roomTypeId: string;
  roomTypeCode: string;
}
export interface RoomView extends RoomInfo {
  state: RoomState;
  current: RoomStay | null;
  next: RoomStay | null;
}

/** Phòng không có lượt nào thì `stayStatus` và mọi cột của lượt ở đều null. */
interface RoomRow extends RoomInfo, RoomStay {
  isActive: boolean;
  stayStatus: 'checked_in' | 'reserved' | null;
  started: boolean;
  ended: boolean;
}

const BOOKING_COLUMNS = `b.id AS "bookingId", b.code, b.channel_code AS "channelCode",
  c.name AS "channelName", b.external_code AS "externalCode",
  b.guest_nickname AS "guestNickname", b.checkin_code AS "checkinCode", b.status,
  b.hold_expires_at AS "holdExpiresAt", b.created_at AS "createdAt",
  k.status AS "ackStatus", k.waiting_since AS "ackWaitingSince",
  k.acknowledged_at AS "ackAt", ks.id AS "ackStaffId", ks.display_name AS "ackStaffName"`;
const BOOKING_TABLES = `bookings b
  JOIN channels c ON c.code = b.channel_code
  LEFT JOIN booking_acks k ON k.booking_id = b.id
  LEFT JOIN staff ks ON ks.id = k.acknowledged_by`;

/** Danh sách cho quầy. Có biệt danh, không có tên, điện thoại hay giấy tờ khách. */
@Injectable()
export class BookingListService {
  constructor(
    private readonly db: DatabaseService,
    private readonly bookingService: BookingService,
  ) {}

  /** Sơ đồ phòng: mỗi phòng kèm lượt đang ở và lượt kế tiếp chưa nhận. */
  async rooms(hotelId: string): Promise<RoomView[]> {
    // Mỗi phòng ra tối đa hai dòng: lượt đang ở, rồi lượt chờ gần nhất.
    const rows = await this.db.query<RoomRow>(
      `SELECT r.id AS "roomId", r.code, rt.id AS "roomTypeId", rt.code AS "roomTypeCode",
         r.is_active AS "isActive", s.*
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       LEFT JOIN LATERAL (
         SELECT DISTINCT ON (br.status) br.status AS "stayStatus",
           br.starts_at <= now() AS started, br.ends_at <= now() AS ended,
           br.id AS "bookingRoomId", b.id AS "bookingId", b.code AS "bookingCode",
           b.guest_nickname AS "guestNickname", br.stay_type AS "stayType",
           br.starts_at AS "startsAt", br.ends_at AS "endsAt",
           br.checked_in_at AS "checkedInAt"
         FROM booking_rooms br JOIN bookings b ON b.id = br.booking_id
         WHERE br.room_id = r.id
           AND (br.status = 'checked_in' OR (br.status = 'reserved' AND br.ends_at > now()))
         ORDER BY br.status, br.starts_at
       ) s ON true
       WHERE r.hotel_id = $1
       ORDER BY r.code, s."stayStatus"`,
      [hotelId],
    );

    const rooms = new Map<string, RoomView>();
    for (const row of rows) {
      const room: RoomView = rooms.get(row.roomId) ?? {
        roomId: row.roomId,
        code: row.code,
        roomTypeId: row.roomTypeId,
        roomTypeCode: row.roomTypeCode,
        state: row.isActive ? 'free' : 'inactive',
        current: null,
        next: null,
      };
      rooms.set(row.roomId, room);
      if (row.stayStatus === null) continue;
      const stay: RoomStay = {
        bookingRoomId: row.bookingRoomId,
        bookingId: row.bookingId,
        bookingCode: row.bookingCode,
        guestNickname: row.guestNickname,
        stayType: row.stayType,
        startsAt: row.startsAt,
        endsAt: row.endsAt,
        checkedInAt: row.checkedInAt,
      };
      if (row.stayStatus === 'checked_in') {
        room.current = stay;
        room.state = row.ended ? 'overdue' : 'occupied';
      } else {
        room.next = stay;
        // Khách cũ còn trong phòng thì trạng thái vẫn theo khách cũ.
        if (row.started && !room.current) room.state = 'awaiting';
      }
    }
    return [...rooms.values()];
  }

  /**
   * Booking có lượt ở chạm khoảng [from, to), theo giờ vào sớm nhất.
   * `awaitingAck`: đơn đang chờ lễ tân bấm nhận.
   * `unsettled`: booking còn lượt đã hết giờ mà chưa chốt (chưa nhận hoặc chưa trả phòng).
   */
  async bookings(hotelId: string, filter: BookingList): Promise<BookingView[]> {
    // Không để đơn đã hết 10 phút vẫn hiện là đang giữ chỗ.
    await this.bookingService.releaseExpiredHolds(hotelId);
    const rows = await this.db.query<BookingRow>(
      // Khách quá giờ vẫn đang ở, nên vẫn thuộc khoảng giờ hiện tại.
      `SELECT ${BOOKING_COLUMNS}
       FROM ${BOOKING_TABLES}
       CROSS JOIN LATERAL (
         SELECT min(br.starts_at) AS first_start FROM booking_rooms br WHERE br.booking_id = b.id
       ) f
       WHERE b.hotel_id = $1
         AND ($2::timestamptz IS NULL OR EXISTS (
           SELECT 1 FROM booking_rooms br WHERE br.booking_id = b.id
             AND LEAST(br.starts_at, br.checked_in_at) < $3::timestamptz
             AND CASE br.status
               WHEN 'checked_in' THEN GREATEST(br.ends_at, now())
               ELSE COALESCE(br.checked_out_at, br.ends_at)
             END > $2))
         AND ($4::text IS NULL OR b.status = $4)
         AND (NOT $5::boolean OR EXISTS (
           SELECT 1 FROM booking_rooms br WHERE br.booking_id = b.id
             AND br.status IN ('reserved', 'checked_in') AND br.ends_at <= now()))
         AND ($6::uuid IS NULL OR (f.first_start, b.id) > (
           SELECT min(br.starts_at), $6::uuid FROM booking_rooms br
           WHERE br.booking_id = $6 AND br.hotel_id = $1))
         AND (NOT $8::boolean OR k.status = 'waiting')
       ORDER BY f.first_start, b.id
       LIMIT $7`,
      [
        hotelId,
        filter.from ?? null,
        filter.to ?? null,
        filter.status ?? null,
        filter.unsettled,
        filter.after ?? null,
        filter.limit,
        filter.awaitingAck,
      ],
    );
    return this.withStays(rows);
  }

  async booking(hotelId: string, bookingId: string): Promise<BookingView> {
    await this.bookingService.releaseExpiredHolds(hotelId);
    const rows = await this.db.query<BookingRow>(
      `SELECT ${BOOKING_COLUMNS}
       FROM ${BOOKING_TABLES}
       WHERE b.id = $1 AND b.hotel_id = $2`,
      [bookingId, hotelId],
    );
    if (rows.length === 0) {
      throw new NotFoundException('Không tìm thấy booking');
    }
    return (await this.withStays(rows))[0];
  }

  private async withStays(bookings: BookingRow[]): Promise<BookingView[]> {
    if (bookings.length === 0) return [];
    const stays = await this.db.query<StayView & { bookingId: string }>(
      `SELECT br.booking_id AS "bookingId", br.id AS "bookingRoomId",
         br.room_type_id AS "roomTypeId", rt.code AS "roomTypeCode",
         br.room_id AS "roomId", r.code AS "roomCode", br.moved_from_id AS "movedFromId",
         br.stay_type AS "stayType", br.status, br.starts_at AS "startsAt",
         br.ends_at AS "endsAt", br.checked_in_at AS "checkedInAt",
         br.checked_out_at AS "checkedOutAt"
       FROM booking_rooms br
       JOIN room_types rt ON rt.id = br.room_type_id
       LEFT JOIN rooms r ON r.id = br.room_id
       WHERE br.booking_id = ANY ($1)
       ORDER BY br.starts_at, br.id`,
      [bookings.map((b) => b.bookingId)],
    );
    const views = new Map(
      bookings.map((b): [string, BookingView] => [b.bookingId, toView(b)]),
    );
    for (const { bookingId, ...stay } of stays) {
      views.get(bookingId)?.stays.push(stay);
    }
    return [...views.values()];
  }
}

function toView({
  ackStatus,
  ackWaitingSince,
  ackAt,
  ackStaffId,
  ackStaffName,
  ...booking
}: BookingRow): BookingView {
  return {
    ...booking,
    ack: ackStatus && {
      status: ackStatus,
      waitingSince: ackWaitingSince,
      acknowledgedAt: ackAt,
      acknowledgedBy: ackStaffId
        ? { id: ackStaffId, displayName: ackStaffName }
        : null,
    },
    stays: [],
  };
}
