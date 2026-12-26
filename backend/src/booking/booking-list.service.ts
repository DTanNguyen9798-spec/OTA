import { Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import {
  type GuestPrivacyFlags,
  guestDetailsVisible,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import type { AckStaff } from './booking-ack.service.js';
import type { BookingList } from './booking.schemas.js';
import {
  BookingService,
  type BookingStatus,
  type CancelledBy,
  type StayStatus,
  type StayType,
} from './booking.service.js';
import { rushSql } from './room-cleaning.service.js';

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
  /**
   * Khoảng phòng bị chiếm database đã ghi (`booking_rooms.occupied`, trigger tính, gồm
   * phút dọn), đúng khoảng ràng buộc chống trùng phòng dùng. Cho sơ đồ phòng theo giờ.
   * Không gồm phần giữ trước cho khách quá giờ (`overstay.ts`, chỉ tính lúc tra).
   * Lượt huỷ, không đến vẫn có khoảng này nhưng không chiếm phòng.
   */
  occupiedFrom: Date;
  occupiedUntil: Date;
}

export interface AckView {
  /** `closed`: đơn bị huỷ khi chưa ai nhận. */
  status: 'waiting' | 'acknowledged' | 'closed';
  waitingSince: Date;
  acknowledgedAt: Date | null;
  acknowledgedBy: AckStaff | null;
}

/**
 * Thông tin khách theo hai nút ẩn danh (`privacy/guest-privacy.ts`). Biệt danh luôn có;
 * họ tên chỉ có khi được thấy đầy đủ, còn lại là null.
 */
interface GuestFields {
  guestNickname: string | null;
  guestFullName: string | null;
  /** true: đang ẩn danh với đơn này, quầy chỉ thấy mã đơn, mã check-in, biệt danh. */
  guestAnonymous: boolean;
}

interface BookingInfo extends GuestFields {
  bookingId: string;
  code: string;
  channelCode: string;
  channelName: string;
  /** Kênh nhắn tin (Zalo, Facebook...): khách trả thẳng khách sạn (câu 71, 86). */
  channelIsMessaging: boolean;
  externalCode: string | null;
  /** Chỉ đơn khách đặt trên app mới có; khách đọc mã này khi nhận phòng. */
  checkinCode: string | null;
  /** Giá đã báo cho khách trên app lúc giữ chỗ, chỉ để tham khảo. null: không có. */
  quotedPriceVnd: number | null;
  /** Đơn không hoàn tiền: huỷ hay không đến vẫn tính công nợ (mục 12). */
  nonRefundable: boolean;
  /** Lúc xác nhận. null: chưa từng xác nhận (kể cả đơn huỷ khi còn giữ chỗ). */
  confirmedAt: Date | null;
  /** Bên huỷ đơn. null: chưa huỷ, hoặc chưa biết (câu 70). */
  cancelledBy: CancelledBy | null;
  status: BookingStatus;
  holdExpiresAt: Date | null;
  createdAt: Date;
}
/** Đơn không có dòng chờ nhận thì `ackStatus` và các cột ack khác đều null. */
interface BookingRow extends Omit<BookingInfo, 'quotedPriceVnd'> {
  /** bigint, pg trả chuỗi. */
  quotedPriceVnd: string | null;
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

export interface RoomStay extends GuestFields {
  bookingRoomId: string;
  bookingId: string;
  bookingCode: string;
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
/**
 * Nhắc "Chưa dọn" (câu 101: A): khách đã trả mà chưa ai bấm "Đã dọn xong". Chỉ để nhắc, phòng
 * vẫn bán, xếp, nhận khách được. `rush`: phút dọn sau lúc trả không giữ đủ (câu 103: A).
 */
export interface RoomCleaningView {
  bookingRoomId: string;
  vacatedAt: Date;
  rush: boolean;
}

export interface RoomView extends RoomInfo {
  state: RoomState;
  current: RoomStay | null;
  next: RoomStay | null;
  /** null: không có gì chờ dọn (kể cả dữ liệu trước câu 101). */
  cleaning: RoomCleaningView | null;
}

/** Phòng không có lượt nào thì `stayStatus` và mọi cột của lượt ở đều null. */
interface RoomRow extends RoomInfo, RoomStay {
  cleaningStayId: string | null;
  cleaningVacatedAt: Date;
  cleaningRush: boolean;
  channelCode: string;
  isActive: boolean;
  stayStatus: 'checked_in' | 'reserved' | null;
  started: boolean;
  ended: boolean;
}

const BOOKING_COLUMNS = `b.id AS "bookingId", b.code, b.channel_code AS "channelCode",
  c.name AS "channelName", c.is_messaging AS "channelIsMessaging",
  b.external_code AS "externalCode",
  b.guest_nickname AS "guestNickname", b.guest_full_name AS "guestFullName",
  b.checkin_code AS "checkinCode", b.quoted_price_vnd AS "quotedPriceVnd",
  b.non_refundable AS "nonRefundable", b.confirmed_at AS "confirmedAt",
  b.cancelled_by AS "cancelledBy", b.status,
  b.hold_expires_at AS "holdExpiresAt", b.created_at AS "createdAt",
  k.status AS "ackStatus", k.waiting_since AS "ackWaitingSince",
  k.acknowledged_at AS "ackAt", ks.id AS "ackStaffId", ks.display_name AS "ackStaffName"`;
const BOOKING_TABLES = `bookings b
  JOIN channels c ON c.code = b.channel_code
  LEFT JOIN booking_acks k ON k.booking_id = b.id
  LEFT JOIN staff ks ON ks.id = k.acknowledged_by`;

/**
 * Danh sách cho quầy. Luôn có biệt danh; họ tên chỉ khi hai nút ẩn danh cho phép
 * (`guestDetailsVisible`). Không có điện thoại hay giấy tờ khách.
 */
@Injectable()
export class BookingListService {
  constructor(
    private readonly db: DatabaseService,
    private readonly bookingService: BookingService,
  ) {}

  /** Sơ đồ phòng: mỗi phòng kèm lượt đang ở và lượt kế tiếp chưa nhận. */
  async rooms(hotelId: string): Promise<RoomView[]> {
    const privacy = await readGuestPrivacy(this.db, hotelId);
    // Mỗi phòng ra tối đa hai dòng: lượt đang ở, rồi lượt chờ gần nhất.
    const rows = await this.db.query<RoomRow>(
      `SELECT r.id AS "roomId", r.code, rt.id AS "roomTypeId", rt.code AS "roomTypeCode",
         r.is_active AS "isActive", rc.booking_room_id AS "cleaningStayId",
         rc.vacated_at AS "cleaningVacatedAt", ${rushSql('vb')} AS "cleaningRush", s.*
       FROM rooms r
       JOIN room_types rt ON rt.id = r.room_type_id
       LEFT JOIN room_cleaning rc ON rc.room_id = r.id AND rc.cleaned_at IS NULL
       LEFT JOIN booking_rooms vb ON vb.id = rc.booking_room_id
       LEFT JOIN LATERAL (
         SELECT DISTINCT ON (br.status) br.status AS "stayStatus",
           br.starts_at <= now() AS started, br.ends_at <= now() AS ended,
           br.id AS "bookingRoomId", b.id AS "bookingId", b.code AS "bookingCode",
           b.channel_code AS "channelCode", b.guest_nickname AS "guestNickname",
           b.guest_full_name AS "guestFullName", br.stay_type AS "stayType",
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
        cleaning: row.cleaningStayId
          ? {
              bookingRoomId: row.cleaningStayId,
              vacatedAt: row.cleaningVacatedAt,
              rush: row.cleaningRush,
            }
          : null,
      };
      rooms.set(row.roomId, room);
      if (row.stayStatus === null) continue;
      const stay: RoomStay = {
        bookingRoomId: row.bookingRoomId,
        bookingId: row.bookingId,
        bookingCode: row.bookingCode,
        ...guestFields(privacy, row.channelCode, row),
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
    const privacy = await readGuestPrivacy(this.db, hotelId);
    const params: unknown[] = [hotelId];
    const param = (value: unknown) => `$${params.push(value)}`;
    // Chỉ ghép điều kiện đang lọc, và lọc lượt ở bằng `IN` không phụ thuộc đơn: PostgreSQL đi
    // từ chỉ mục của lượt ở, không phải xét từng đơn cũ của khách sạn.
    const where = ['b.hotel_id = $1'];
    if (filter.from && filter.to) {
      const from = `${param(filter.from)}::timestamptz`;
      const to = `${param(filter.to)}::timestamptz`;
      // Khách quá giờ vẫn đang ở, nên vẫn thuộc khoảng giờ hiện tại.
      where.push(`b.id IN (
           SELECT br.booking_id FROM booking_rooms br WHERE br.hotel_id = $1
             AND LEAST(br.starts_at, br.checked_in_at) < ${to}
             AND (COALESCE(br.checked_out_at, br.ends_at) > ${from}
               OR (br.status = 'checked_in' AND now() > ${from})))`);
    }
    if (filter.status) where.push(`b.status = ${param(filter.status)}`);
    if (filter.unsettled) {
      where.push(`b.id IN (
           SELECT br.booking_id FROM booking_rooms br WHERE br.hotel_id = $1
             AND br.status IN ('reserved', 'checked_in') AND br.ends_at <= now())`);
    }
    if (filter.after) {
      const after = `${param(filter.after)}::uuid`;
      where.push(`(f.first_start, b.id) > (
           SELECT min(br.starts_at), ${after} FROM booking_rooms br
           WHERE br.booking_id = ${after} AND br.hotel_id = $1)`);
    }
    if (filter.awaitingAck) where.push(`k.status = 'waiting'`);
    const rows = await this.db.query<BookingRow>(
      `SELECT ${BOOKING_COLUMNS}
       FROM ${BOOKING_TABLES}
       CROSS JOIN LATERAL (
         SELECT min(br.starts_at) AS first_start FROM booking_rooms br WHERE br.booking_id = b.id
       ) f
       WHERE ${where.join('\n         AND ')}
       ORDER BY f.first_start, b.id
       LIMIT ${param(filter.limit)}`,
      params,
    );
    return this.withStays(privacy, rows);
  }

  async booking(hotelId: string, bookingId: string): Promise<BookingView> {
    await this.bookingService.releaseExpiredHolds(hotelId);
    const privacy = await readGuestPrivacy(this.db, hotelId);
    const rows = await this.db.query<BookingRow>(
      `SELECT ${BOOKING_COLUMNS}
       FROM ${BOOKING_TABLES}
       WHERE b.id = $1 AND b.hotel_id = $2`,
      [bookingId, hotelId],
    );
    if (rows.length === 0) {
      throw new NotFoundException('Không tìm thấy booking');
    }
    return (await this.withStays(privacy, rows))[0];
  }

  private async withStays(
    privacy: GuestPrivacyFlags,
    bookings: BookingRow[],
  ): Promise<BookingView[]> {
    if (bookings.length === 0) return [];
    const stays = await this.db.query<StayView & { bookingId: string }>(
      `SELECT br.booking_id AS "bookingId", br.id AS "bookingRoomId",
         br.room_type_id AS "roomTypeId", rt.code AS "roomTypeCode",
         br.room_id AS "roomId", r.code AS "roomCode", br.moved_from_id AS "movedFromId",
         br.stay_type AS "stayType", br.status, br.starts_at AS "startsAt",
         br.ends_at AS "endsAt", br.checked_in_at AS "checkedInAt",
         br.checked_out_at AS "checkedOutAt",
         lower(br.occupied) AS "occupiedFrom", upper(br.occupied) AS "occupiedUntil"
       FROM booking_rooms br
       JOIN room_types rt ON rt.id = br.room_type_id
       LEFT JOIN rooms r ON r.id = br.room_id
       WHERE br.booking_id = ANY ($1)
       ORDER BY br.starts_at, br.id`,
      [bookings.map((b) => b.bookingId)],
    );
    const views = new Map(
      bookings.map((b): [string, BookingView] => [
        b.bookingId,
        toView(privacy, b),
      ]),
    );
    for (const { bookingId, ...stay } of stays) {
      views.get(bookingId)?.stays.push(stay);
    }
    return [...views.values()];
  }
}

/** Áp hai nút ẩn danh lên một đơn: đang ẩn thì bỏ họ tên, chỉ giữ biệt danh. */
export function guestFields(
  privacy: GuestPrivacyFlags,
  channelCode: string,
  guest: Pick<GuestFields, 'guestNickname' | 'guestFullName'>,
): GuestFields {
  const visible = guestDetailsVisible(privacy, channelCode);
  return {
    guestNickname: guest.guestNickname,
    guestFullName: visible ? guest.guestFullName : null,
    guestAnonymous: !visible,
  };
}

function toView(
  privacy: GuestPrivacyFlags,
  {
    ackStatus,
    ackWaitingSince,
    ackAt,
    ackStaffId,
    ackStaffName,
    quotedPriceVnd,
    ...booking
  }: BookingRow,
): BookingView {
  return {
    ...booking,
    quotedPriceVnd: quotedPriceVnd === null ? null : Number(quotedPriceVnd),
    ...guestFields(privacy, booking.channelCode, booking),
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
