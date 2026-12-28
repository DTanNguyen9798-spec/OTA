import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  GUEST_APP_CHANNEL,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import {
  checkSettlementPeriod,
  readNewBookingPeriod,
  readSettlementPeriod,
} from '../settlement/settlement-period.js';
import { roomChanged, translateErrors } from './booking.errors.js';
import { markDepositRefund } from './guest-verification.js';
import {
  assertTypeCapacity,
  EMPTY_TYPE_BLOCKS,
  overstayBlocksSql,
  readOverstayHoldMinutes,
  snapshotTypeBlocks,
} from './overstay.js';

export const HOLD_MINUTES = 10;

/**
 * Kênh không đánh dấu không hoàn tiền: `direct` (app Khách, cọc hoàn theo quy tắc riêng, mục 8
 * "Hoàn cọc") và `walk_in` (khách tại quầy đã nhận phòng). Các kênh khác theo cài đặt của
 * Chủ (câu 52), database chặn: trigger `bookings_non_refundable_channel`.
 */
const NON_REFUNDABLE_EXCLUDED_CHANNELS = ['direct', 'walk_in'];

export const STAY_TYPES = ['hour', 'night', 'day'] as const;
export type StayType = (typeof STAY_TYPES)[number];
export const BOOKING_STATUSES = [
  'held',
  'confirmed',
  'cancelled',
  'expired',
] as const;
export type BookingStatus = (typeof BOOKING_STATUSES)[number];
/** Bên huỷ đơn (câu 70). Chưa biết thì để NULL, đối soát như trước khi có cột này. */
export type CancelledBy = 'guest' | 'hotel';
export type StayStatus =
  'reserved' | 'checked_in' | 'checked_out' | 'cancelled' | 'no_show';

/** Người thao tác, lấy từ phiên đăng nhập. Nhật ký ghi theo người này. */
export interface BookingActor {
  hotelId: string;
  staffId: string;
}

export interface BookingState {
  bookingId: string;
  status: BookingStatus;
}

interface LockedBooking {
  status: BookingStatus;
  overdue: boolean;
  externalCode: string | null;
  /** Kênh của booking có cấp mã đơn hay không. */
  hasExternalCode: boolean;
  /** Khách tự đặt trên app. */
  fromApp: boolean;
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
  /** Chỉ hiển thị khi khách không có biệt danh. */
  guestFullName?: string;
  rooms: RoomRequest[];
  /** Người nhập đã đọc cảnh báo kỳ đối soát đã qua (409 `settlement_period_ended`). */
  confirmEndedPeriod?: boolean;
}

/** Một ô của lưới tồn phòng: hạng × block 30 phút. */
export interface RoomTypeInventory {
  roomTypeId: string;
  code: string;
  name: string;
  blockStart: Date;
  /** Số phòng đang tính cho block (dòng tồn phòng, hoặc số phòng đang hoạt động). */
  total: number;
  booked: number;
  held: number;
  blocked: number;
  /** Khách quá giờ vẫn ở trong block. */
  overstay: number;
  /** Còn bán được cho block này. */
  sellable: number;
}

export interface RoomTypeAvailability {
  roomTypeId: string;
  code: string;
  name: string;
  available: number;
}

/**
 * Số phòng trống do trigger trong PostgreSQL giữ đúng; service không tự cộng trừ.
 * Mỗi thao tác ghi nhật ký trong cùng transaction; nhật ký không có biệt danh khách.
 */
@Injectable()
export class BookingService {
  /** Khách quá giờ: giữ trước bao nhiêu phút (overstay.ts). Đọc một lần lúc khởi động. */
  readonly overstayMinutes = readOverstayHoldMinutes(process.env);

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  /**
   * Số phòng còn bán được của từng hạng trong SUỐT khoảng giờ. Giờ vào đã qua (nhập bù đơn)
   * mà khoảng giờ còn kéo tới block đang chạy thì bỏ qua các block đã kết thúc: chúng không
   * còn chiếm phòng của ai. Khoảng nằm trọn trong quá khứ thì vẫn xét mọi block. Cùng quy
   * tắc với trigger `booking_rooms_apply_inventory` (migration `don-vao-lui-gio`).
   */
  async findAvailability(
    hotelId: string,
    startsAt: Date,
    endsAt: Date,
  ): Promise<RoomTypeAvailability[]> {
    this.checkPeriod(startsAt, endsAt);
    await this.releaseExpiredHolds(hotelId);
    return this.db.query<RoomTypeAvailability>(
      // Cộng thêm phút dọn để kết quả khớp với lúc giữ chỗ thật. Đi qua mọi block của
      // khoảng giờ: block chưa có dòng tồn phòng vẫn có thể bận vì khách quá giờ.
      `WITH overstay AS MATERIALIZED (${overstayBlocksSql('br.hotel_id = $1', '$4')})
       SELECT rt.id AS "roomTypeId", rt.code, rt.name,
         GREATEST(0, LEAST(n.active, (
           SELECT min(COALESCE(a.total_rooms, n.active)
               - COALESCE(a.booked + a.held + a.blocked, 0) - COALESCE(o.n, 0))
           FROM blocks_of(tstzrange(
             $2, $3::timestamptz + make_interval(mins => h.cleaning_minutes))) AS s (blk)
           LEFT JOIN room_availability a
             ON a.room_type_id = rt.id AND a.block_start = s.blk
           LEFT JOIN overstay o ON o.room_type_id = rt.id AND o.block_start = s.blk
           WHERE s.blk >= cur.blk
             OR $3::timestamptz + make_interval(mins => h.cleaning_minutes) <= cur.blk
         )))::int AS available
       FROM room_types rt JOIN hotels h ON h.id = rt.hotel_id
       CROSS JOIN LATERAL (
         SELECT count(*) AS active FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active
       ) n
       CROSS JOIN (
         SELECT date_bin('30 minutes', now(), 'epoch'::timestamptz) AS blk
       ) cur
       WHERE rt.hotel_id = $1
       ORDER BY rt.sort_order, rt.code`,
      [hotelId, startsAt, endsAt, this.overstayMinutes],
    );
  }

  /**
   * Lưới tồn phòng: từng hạng, từng block 30 phút trong khoảng giờ. Số còn bán cho từng
   * block cùng cách tính với `findAvailability` (đã trừ khách quá giờ), nhưng KHÔNG cộng
   * phút dọn của đơn sắp đặt, và trả cả block đã qua. Vì vậy các ô "còn bán" liền nhau
   * chưa chắc giữ được chỗ nếu block sau kín. Block chưa có dòng `room_availability` nghĩa
   * là chưa có ai đặt.
   */
  async findInventory(
    hotelId: string,
    startsAt: Date,
    endsAt: Date,
  ): Promise<RoomTypeInventory[]> {
    this.checkPeriod(startsAt, endsAt);
    await this.releaseExpiredHolds(hotelId);
    return this.db.query<RoomTypeInventory>(
      `WITH overstay AS MATERIALIZED (${overstayBlocksSql('br.hotel_id = $1', '$4')}),
       blocks AS (
         SELECT generate_series(
           date_bin('30 minutes', $2::timestamptz, 'epoch'::timestamptz),
           $3::timestamptz - interval '1 microsecond',
           interval '30 minutes') AS blk
       )
       SELECT rt.id AS "roomTypeId", rt.code, rt.name,
         s.blk AS "blockStart",
         COALESCE(a.total_rooms, n.active)::int AS total,
         COALESCE(a.booked, 0)::int AS booked,
         COALESCE(a.held, 0)::int AS held,
         COALESCE(a.blocked, 0)::int AS blocked,
         COALESCE(o.n, 0)::int AS overstay,
         GREATEST(0, LEAST(n.active, COALESCE(a.total_rooms, n.active)
           - COALESCE(a.booked, 0) - COALESCE(a.held, 0)
           - COALESCE(a.blocked, 0) - COALESCE(o.n, 0)))::int AS sellable
       FROM room_types rt
       CROSS JOIN LATERAL (
         SELECT count(*) AS active FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active
       ) n
       CROSS JOIN blocks s
       LEFT JOIN room_availability a
         ON a.room_type_id = rt.id AND a.block_start = s.blk
       LEFT JOIN overstay o ON o.room_type_id = rt.id AND o.block_start = s.blk
       WHERE rt.hotel_id = $1
       ORDER BY rt.sort_order, rt.code, s.blk`,
      [hotelId, startsAt, endsAt, this.overstayMinutes],
    );
  }

  /** Giữ chỗ 10 phút. Không đủ phòng cho bất kỳ dòng nào thì không giữ dòng nào. */
  async hold(
    actor: BookingActor,
    request: HoldRequest,
  ): Promise<{ bookingId: string; code: string; holdExpiresAt: Date }> {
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

    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const { rows } = await tx.query<{
          bookingId: string;
          code: string;
          holdExpiresAt: Date;
        }>(
          `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, guest_full_name,
              status, hold_expires_at)
           VALUES ($1, $2, $3, $4, 'held', now() + make_interval(mins => $5))
           RETURNING id AS "bookingId", code, hold_expires_at AS "holdExpiresAt"`,
          [
            actor.hotelId,
            request.channelCode,
            request.guestNickname ?? null,
            request.guestFullName?.trim() || null,
            HOLD_MINUTES,
          ],
        );
        const stayIds: string[] = [];
        for (const room of rooms) {
          const { rows: stay } = await tx.query<{ id: string }>(
            `INSERT INTO booking_rooms
               (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
             VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
            [
              actor.hotelId,
              rows[0].bookingId,
              room.roomTypeId,
              room.stayType,
              room.startsAt,
              room.endsAt,
            ],
          );
          stayIds.push(stay[0].id);
        }
        await assertTypeCapacity(
          tx,
          actor.hotelId,
          EMPTY_TYPE_BLOCKS,
          stayIds,
          this.overstayMinutes,
        );
        // Nhập bù đơn lùi giờ (câu 52, 68): giờ ra rơi vào kỳ đã qua thì hỏi, kỳ đã khoá
        // thì chặn. Kiểm sau khi ghi để lỗi kênh, hết phòng báo trước; lỗi thì không còn
        // gì vì cả transaction huỷ. Kỳ bị khoá sau bước này thì trigger chặn lúc xác nhận.
        const endedPeriod = checkSettlementPeriod(
          await readNewBookingPeriod(tx, rows[0].bookingId),
          request.confirmEndedPeriod,
          true,
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.held',
          target: { type: 'booking', id: rows[0].bookingId },
          details: {
            channel: request.channelCode,
            rooms: rooms.length,
            ...endedPeriod,
          },
        });
        return rows[0];
      }),
    );
  }

  /**
   * Gọi lại nhiều lần vẫn an toàn: booking đã xác nhận thì coi như thành công.
   * Mã đơn của kênh nhập ở bước này, không nhập lúc giữ chỗ: giữ chỗ hết hạn sẽ chiếm mất mã.
   */
  async confirm(
    actor: BookingActor,
    bookingId: string,
    externalCode?: string,
  ): Promise<BookingState> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status === 'confirmed') {
          // Không lặng lẽ bỏ qua mã vừa gõ.
          if (
            externalCode !== undefined &&
            externalCode !== booking.externalCode
          ) {
            throw new ConflictException(
              'Booking đã xác nhận trước đó, mã đơn của kênh không được lưu',
            );
          }
          return { bookingId, status: booking.status };
        }
        if (booking.status !== 'held' || booking.overdue) {
          throw new ConflictException('Đã hết thời gian giữ chỗ');
        }
        // Khách chưa quyết định đặt: xác nhận hộ thì phòng bị chiếm dù khách bỏ ngang.
        if (booking.fromApp) {
          throw new ConflictException(
            'Khách đang giữ chỗ trên app, chỉ khách xác nhận được đơn này',
          );
        }
        if (externalCode !== undefined && !booking.hasExternalCode) {
          throw new BadRequestException('Kênh này không có mã đơn');
        }
        await this.lockRoomTypes(tx, [bookingId]);
        await tx.query(
          `UPDATE bookings SET status = 'confirmed', external_code = $2 WHERE id = $1`,
          [bookingId, externalCode ?? null],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.confirmed',
          target: { type: 'booking', id: bookingId },
          details: externalCode === undefined ? {} : { hasExternalCode: true },
        });
        return { bookingId, status: 'confirmed' };
      }),
    );
  }

  /**
   * Bổ sung mã đơn của kênh cho booking đã xác nhận mà lúc xác nhận quên nhập.
   * Chỉ điền khi đang trống, không sửa mã đã có. Không đổi trạng thái, tiền hay phòng.
   */
  async addExternalCode(
    actor: BookingActor,
    bookingId: string,
    externalCode: string,
  ): Promise<BookingState> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status !== 'confirmed') {
          throw new ConflictException(
            'Chỉ bổ sung mã đơn cho booking đã xác nhận',
          );
        }
        if (!booking.hasExternalCode) {
          throw new BadRequestException('Kênh này không có mã đơn');
        }
        if (booking.externalCode !== null) {
          throw new ConflictException(
            'Booking đã có mã đơn của kênh, không sửa được',
          );
        }
        await tx.query(
          `UPDATE bookings SET external_code = $2
           WHERE id = $1 AND external_code IS NULL`,
          [bookingId, externalCode],
        );
        // Không ghi mã vào nhật ký.
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.external_code_added',
          target: { type: 'booking', id: bookingId },
          details: {},
        });
        return { bookingId, status: booking.status };
      }),
    );
  }

  /**
   * Đánh dấu hoặc bỏ đánh dấu đơn không hoàn tiền (mục 12, "Huỷ"). Cờ chỉ đổi cách đối soát
   * (`booking_settlement`: huỷ hay không đến vẫn tính công nợ), không đổi trạng thái, phòng
   * hay tiền đã thu. Chỉ đơn đã xác nhận, hoặc đã huỷ sau khi xác nhận; không nhận đơn app Khách và khách tại
   * quầy. Kênh Chủ đã tắt thì không đánh dấu thêm (409, trigger trong database), nhưng đơn
   * đã đánh dấu vẫn giữ và bỏ đánh dấu được. Gửi lại đúng giá trị đang có thì không ghi nhật ký.
   */
  async setNonRefundable(
    actor: BookingActor,
    bookingId: string,
    nonRefundable: boolean,
    confirmEndedPeriod = false,
  ): Promise<{ bookingId: string; nonRefundable: boolean }> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const { rows } = await tx.query<{
          status: BookingStatus;
          channelCode: string;
          nonRefundable: boolean;
          wasConfirmed: boolean;
        }>(
          `SELECT status, channel_code AS "channelCode", non_refundable AS "nonRefundable",
             confirmed_at IS NOT NULL AS "wasConfirmed"
           FROM bookings WHERE id = $1 AND hotel_id = $2 FOR UPDATE`,
          [bookingId, actor.hotelId],
        );
        if (rows.length === 0) {
          throw new NotFoundException('Không tìm thấy booking');
        }
        const booking = rows[0];
        if (NON_REFUNDABLE_EXCLUDED_CHANNELS.includes(booking.channelCode)) {
          throw new BadRequestException(
            'Đơn của kênh này không đánh dấu không hoàn tiền',
          );
        }
        // Đơn huỷ khi còn giữ chỗ (chưa từng xác nhận) không có công nợ để tính.
        if (
          !booking.wasConfirmed ||
          (booking.status !== 'confirmed' && booking.status !== 'cancelled')
        ) {
          throw new ConflictException(
            'Chỉ đánh dấu đơn đã xác nhận hoặc đã huỷ',
          );
        }
        if (booking.nonRefundable === nonRefundable) {
          return { bookingId, nonRefundable };
        }
        const endedPeriod = checkSettlementPeriod(
          await readSettlementPeriod(tx, bookingId),
          confirmEndedPeriod,
        );
        await tx.query(
          'UPDATE bookings SET non_refundable = $2 WHERE id = $1',
          [bookingId, nonRefundable],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.non_refundable_updated',
          target: { type: 'booking', id: bookingId },
          details: {
            from: booking.nonRefundable,
            to: nonRefundable,
            status: booking.status,
            ...endedPeriod,
          },
        });
        return { bookingId, nonRefundable };
      }),
    );
  }

  /**
   * Sửa bên huỷ của đơn đã huỷ sau khi xác nhận (chọn nhầm lúc huỷ, hoặc đơn huỷ trước khi có
   * câu hỏi này). Chỉ đổi cách đối soát, không đổi cọc. Quyền, kênh và kỳ đã qua như
   * `setNonRefundable`. Gửi lại đúng giá trị đang có thì không ghi.
   */
  async setCancelledBy(
    actor: BookingActor,
    bookingId: string,
    cancelledBy: CancelledBy,
    confirmEndedPeriod = false,
  ): Promise<{ bookingId: string; cancelledBy: CancelledBy }> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const { rows } = await tx.query<{
          status: BookingStatus;
          channelCode: string;
          cancelledBy: CancelledBy | null;
          wasConfirmed: boolean;
        }>(
          `SELECT status, channel_code AS "channelCode", cancelled_by AS "cancelledBy",
             confirmed_at IS NOT NULL AS "wasConfirmed"
           FROM bookings WHERE id = $1 AND hotel_id = $2 FOR UPDATE`,
          [bookingId, actor.hotelId],
        );
        if (rows.length === 0) {
          throw new NotFoundException('Không tìm thấy booking');
        }
        const booking = rows[0];
        if (NON_REFUNDABLE_EXCLUDED_CHANNELS.includes(booking.channelCode)) {
          throw new BadRequestException('Đơn của kênh này không sửa bên huỷ');
        }
        if (booking.status !== 'cancelled' || !booking.wasConfirmed) {
          throw new ConflictException('Chỉ sửa bên huỷ của đơn đã huỷ');
        }
        if (booking.cancelledBy === cancelledBy) {
          return { bookingId, cancelledBy };
        }
        const endedPeriod = checkSettlementPeriod(
          await readSettlementPeriod(tx, bookingId),
          confirmEndedPeriod,
        );
        await tx.query('UPDATE bookings SET cancelled_by = $2 WHERE id = $1', [
          bookingId,
          cancelledBy,
        ]);
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.cancelled_by_updated',
          target: { type: 'booking', id: bookingId },
          details: {
            from: booking.cancelledBy,
            to: cancelledBy,
            ...endedPeriod,
          },
        });
        return { bookingId, cancelledBy };
      }),
    );
  }

  /**
   * Huỷ và nhả mọi phòng. Gọi lại thì không đổi gì, trả về trạng thái đang có (bên huỷ gửi
   * kèm lần sau không ghi đè, muốn sửa thì `setCancelledBy`). Có `cancelledBy` thì đơn đã chốt
   * không đến thuộc kỳ đối soát đã qua phải xác nhận lại, vì số của kỳ có thể đổi.
   */
  async cancel(
    actor: BookingActor,
    bookingId: string,
    cancelledBy?: CancelledBy,
    confirmEndedPeriod = false,
  ): Promise<BookingState> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status === 'cancelled' || booking.status === 'expired') {
          return { bookingId, status: booking.status };
        }
        const by = booking.status === 'confirmed' ? cancelledBy : undefined;
        const endedPeriod =
          by &&
          checkSettlementPeriod(
            await readSettlementPeriod(tx, bookingId),
            confirmEndedPeriod,
          );
        return this.cancelLocked(
          tx,
          actor,
          bookingId,
          booking,
          by,
          endedPeriod,
        );
      }),
    );
  }

  /**
   * Bỏ giữ chỗ: chỉ huỷ khi đơn còn đang giữ (kiểm trong transaction, sau khi khoá đơn).
   * Đơn đã xác nhận, đã huỷ hay đã hết hạn thì không đổi gì, trả về trạng thái đang có,
   * để quầy bấm "Bỏ đơn" sau một lần xác nhận chưa rõ kết quả không huỷ nhầm đơn đã thành.
   * Chỗ giữ của app đã quá hạn thì thành `expired`, xem `cancelLocked`.
   */
  async releaseHold(
    actor: BookingActor,
    bookingId: string,
  ): Promise<BookingState> {
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockBooking(tx, actor.hotelId, bookingId);
        if (booking.status !== 'held') {
          return { bookingId, status: booking.status };
        }
        return this.cancelLocked(tx, actor, bookingId, booking);
      }),
    );
  }

  /**
   * Huỷ đơn đã khoá (đang `held` hoặc `confirmed`). Khách sạn huỷ chỗ thì cọc của khách
   * (nếu có) cần hoàn đủ, đánh dấu trong cùng transaction.
   *
   * Ngoại lệ: chỗ giữ của app đã quá 10 phút mà chưa được dọn thì coi như đã hết hạn
   * (`expired`, như `releaseExpiredHolds`), không phải khách sạn huỷ: không đánh dấu hoàn,
   * cọc nằm chờ khách dùng lại cho chỗ giữ mới (`GuestVerifier.move` chỉ nhận `expired`).
   *
   * `cancelledBy` chỉ ghi cho đơn đã xác nhận và chỉ đổi đối soát: cọc vẫn hoàn đủ như trước,
   * kể cả khi quầy huỷ giúp khách.
   */
  private async cancelLocked(
    tx: pg.PoolClient,
    actor: BookingActor,
    bookingId: string,
    booking: LockedBooking,
    cancelledBy?: CancelledBy,
    endedPeriod?: object,
  ): Promise<BookingState> {
    const lapsed =
      booking.status === 'held' && booking.overdue && booking.fromApp;
    const status = lapsed ? 'expired' : 'cancelled';
    await this.lockRoomTypes(tx, [bookingId]);
    await this.setStatus(tx, bookingId, status);
    if (cancelledBy) {
      await tx.query('UPDATE bookings SET cancelled_by = $2 WHERE id = $1', [
        bookingId,
        cancelledBy,
      ]);
    }
    if (!lapsed) await markDepositRefund(tx, bookingId, 'hotel_cancelled');
    await this.audit.record(tx, {
      hotelId: actor.hotelId,
      actorId: actor.staffId,
      action: 'booking.cancelled',
      target: { type: 'booking', id: bookingId },
      details: lapsed
        ? { fromStatus: booking.status, toStatus: 'expired' }
        : {
            fromStatus: booking.status,
            ...(cancelledBy && { cancelledBy }),
            ...endedPeriod,
          },
    });
    return { bookingId, status };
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
    // Giữ chỗ đã hết 10 phút không được chặn khách chuyển phòng.
    await this.releaseExpiredHolds(actor.hotelId);
    return translateErrors(() =>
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
        const { rows: lockedTypes } = await tx.query<{ id: string }>(
          `SELECT id FROM room_types WHERE id IN (
             SELECT br.room_type_id FROM booking_rooms br WHERE br.id = $1
             UNION
             SELECT r.room_type_id FROM rooms r
             WHERE r.id = $2
                OR r.id = (SELECT br.room_id FROM booking_rooms br WHERE br.id = $1)
           )
           ORDER BY id FOR NO KEY UPDATE`,
          [bookingRoomId, newRoomId],
        );
        // Truy vấn con đọc hạng phòng trước lúc chờ khoá. Đổi hạng vừa xong trong lúc chờ thì
        // mình đang giữ hạng cũ: đọc lại, khác thì báo thử lại.
        const { rowCount: retyped } = await tx.query(
          `SELECT 1 FROM rooms r
           WHERE (r.id = $2
                  OR r.id = (SELECT br.room_id FROM booking_rooms br WHERE br.id = $1))
             AND r.room_type_id <> ALL ($3::uuid[])`,
          [bookingRoomId, newRoomId, lockedTypes.map((t) => t.id)],
        );
        if (retyped) throw roomChanged();

        const before = await snapshotTypeBlocks(tx, [bookingRoomId]);
        // Lấy giờ sau khi đã có khoá: now() là lúc mở transaction, có thể sớm hơn lúc khách
        // trước trả phòng mới, khi đó phòng đã trống vẫn bị báo trùng.
        const { rows: closed } = await tx.query<{
          overdue: boolean;
          roomId: string;
        }>(
          `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = clock_timestamp()
           WHERE id = $1 AND status = 'checked_in' AND room_id <> $2
           RETURNING ends_at <= checked_out_at AS overdue, room_id AS "roomId"`,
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
           SELECT hotel_id, booking_id, room_type_id, $2, id, stay_type, checked_out_at, ends_at
           FROM booking_rooms WHERE id = $1
           RETURNING id AS "bookingRoomId"`,
          [bookingRoomId, newRoomId],
        );
        await tx.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
          [opened[0].bookingRoomId],
        );
        // Sang hạng khác là bán thêm ở hạng mới. Cùng hạng thì block đang chạy (tới hết phút
        // dọn của phòng cũ) vẫn tăng một phòng, nên hạng đầy thì vẫn bị chặn như database.
        await assertTypeCapacity(
          tx,
          actor.hotelId,
          before,
          [bookingRoomId, opened[0].bookingRoomId],
          this.overstayMinutes,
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

  /**
   * Gợi ý phòng cho lượt chưa gán: phòng cùng hạng mà khách cùng tên đang hoặc sắp ở,
   * trả trong vòng 24 giờ trước giờ vào mới. Chỉ là gợi ý, lễ tân quyết định.
   *
   * Riêng tư: đơn nào khách sạn không được thấy họ tên (ẩn danh, như `guestFields`) thì
   * chỉ so theo biệt danh, không lấy họ tên thay, ở cả hai phía. Không thì gợi ý sẽ nối
   * các lượt ở bằng cái tên khách sạn không được thấy.
   */
  async suggestRooms(
    hotelId: string,
    bookingRoomId: string,
  ): Promise<{ roomId: string; roomCode: string }[]> {
    const target = await this.db.query(
      'SELECT 1 FROM booking_rooms WHERE id = $1 AND hotel_id = $2',
      [bookingRoomId, hotelId],
    );
    if (target.length === 0)
      throw new NotFoundException('Không tìm thấy lượt ở');
    const privacy = await readGuestPrivacy(this.db, hotelId);
    // Cùng quy tắc với guestDetailsVisible: $2 nút khách sạn, $3 nút app Khách.
    const nameOf = (b: string) =>
      `guest_key(${b}.guest_nickname, CASE WHEN NOT $2::boolean
         AND (NOT $3::boolean OR ${b}.channel_code <> $4) THEN ${b}.guest_full_name END)`;
    return this.db.query<{ roomId: string; roomCode: string }>(
      `SELECT DISTINCT r.id AS "roomId", r.code AS "roomCode"
       FROM booking_rooms br
       JOIN bookings b ON b.id = br.booking_id
       JOIN booking_rooms prev ON prev.hotel_id = br.hotel_id AND prev.id <> br.id
         AND prev.status IN ('reserved', 'checked_in')
         AND prev.ends_at BETWEEN br.starts_at - interval '24 hours' AND br.starts_at
       JOIN bookings pb ON pb.id = prev.booking_id AND pb.status = 'confirmed'
       JOIN rooms r ON r.id = prev.room_id AND r.is_active
         AND r.room_type_id = br.room_type_id
       WHERE br.id = $1 AND br.status = 'reserved' AND br.room_id IS NULL
         AND ${nameOf('pb')} = ${nameOf('b')}
         AND NOT EXISTS (
           SELECT 1 FROM booking_rooms busy
           WHERE busy.room_id = r.id AND busy.occupied && br.occupied
             AND busy.status IN ('reserved', 'checked_in', 'checked_out')
         )
       ORDER BY r.code`,
      [
        bookingRoomId,
        privacy.hotelAnonymous,
        privacy.guestAppAnonymous,
        GUEST_APP_CHANNEL,
      ],
    );
  }

  /** Nhả các giữ chỗ quá 10 phút. Trả về số booking đã nhả. */
  async releaseExpiredHolds(hotelId: string): Promise<number> {
    return this.db.transaction(async (tx) => {
      // SKIP LOCKED: booking đang được xác nhận ở nơi khác thì bỏ qua, không chờ.
      const { rows } = await tx.query<{ id: string }>(
        `SELECT id FROM bookings
         WHERE hotel_id = $1 AND status = 'held' AND hold_expires_at <= now()
         FOR UPDATE SKIP LOCKED`,
        [hotelId],
      );
      if (rows.length === 0) return 0;
      const ids = rows.map((row) => row.id);
      await this.lockRoomTypes(tx, ids);
      await tx.query(
        `UPDATE bookings SET status = 'expired' WHERE id = ANY ($1)`,
        [ids],
      );
      return ids.length;
    });
  }

  /**
   * Khoá mọi hạng mà các booking này đang chiếm, theo thứ tự id. Trigger sửa tồn phòng theo
   * từng lượt ở, nên đụng nhiều lượt mà không khoá trước thì có thể chờ vòng với quầy.
   */
  async lockRoomTypes(tx: pg.PoolClient, bookingIds: string[]): Promise<void> {
    await tx.query(
      `SELECT 1 FROM room_types WHERE id IN (
         SELECT room_type_id FROM booking_rooms WHERE booking_id = ANY ($1)
         UNION
         SELECT r.room_type_id FROM booking_rooms br JOIN rooms r ON r.id = br.room_id
         WHERE br.booking_id = ANY ($1)
       )
       ORDER BY id FOR NO KEY UPDATE`,
      [bookingIds],
    );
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
  ): Promise<LockedBooking> {
    const { rows } = await tx.query<LockedBooking>(
      `SELECT b.status, b.external_code AS "externalCode",
         c.has_external_code AS "hasExternalCode",
         b.device_hash IS NOT NULL AS "fromApp",
         COALESCE(b.hold_expires_at <= clock_timestamp(), false) AS overdue
       FROM bookings b JOIN channels c ON c.code = b.channel_code
       WHERE b.id = $1 AND b.hotel_id = $2 FOR UPDATE OF b`,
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
}
