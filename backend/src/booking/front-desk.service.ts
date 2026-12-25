import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { type AuditAction, AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { BookingAckService } from './booking-ack.service.js';
import { rushSql } from './room-cleaning.service.js';
import {
  checkSettlementPeriod,
  readNewBookingPeriod,
  readSettlementPeriod,
} from '../settlement/settlement-period.js';
import {
  roomChanged,
  translateErrors,
  UNKNOWN_REFERENCE,
} from './booking.errors.js';
import {
  type AmendStay,
  type CompleteStay,
  notTooLong,
  TOO_LONG,
  type WalkIn,
} from './booking.schemas.js';
import {
  assertTypeCapacity,
  EMPTY_TYPE_BLOCKS,
  snapshotTypeBlocks,
} from './overstay.js';
import {
  type BookingActor,
  BookingService,
  type BookingStatus,
  type StayStatus,
} from './booking.service.js';

export interface StayState {
  bookingRoomId: string;
  bookingId: string;
  status: StayStatus;
  roomId: string | null;
  startsAt: Date;
  endsAt: Date;
  checkedInAt: Date | null;
  checkedOutAt: Date | null;
}

interface LockedStay extends StayState {
  /** Khách đã chuyển sang lượt khác, lượt này chỉ còn là lịch sử. */
  movedAway: boolean;
  /** Giờ của database, đọc sau khi đã giữ khoá. */
  now: Date;
}

interface Change {
  action: AuditAction;
  details: Record<string, string | boolean | null>;
  /** `work` đã tự gọi `assertTypeCapacity` sau lần ghi cuối, khỏi kiểm lại. */
  capacityChecked?: boolean;
}

/** Trả phòng: thêm cờ dọn gấp (câu 103: A). */
export interface CheckOutState extends StayState {
  /** Phút dọn sau lúc trả thật không giữ đủ mà có khách thật cần phòng (`rushSql`). */
  cleaningRush: boolean;
}

/** Khoảng chiếm phòng dài ra mà vướng lượt khác cùng phòng hoặc hết hạng. */
function isTurnoverConflict(error: unknown): boolean {
  return (
    error instanceof pg.DatabaseError &&
    ((error.code === '23P01' &&
      error.constraint === 'booking_rooms_no_overlap') ||
      (error.code === '23514' &&
        error.constraint === 'room_availability_capacity'))
  );
}

/** Lượt ở "đã chốt" (mục 2: Checked in, No-show; thêm đã trả phòng). */
export const CLOSED_STAY_STATUSES: readonly StayStatus[] = [
  'checked_in',
  'checked_out',
  'no_show',
];

const STAY_COLUMNS = `id AS "bookingRoomId", booking_id AS "bookingId", status,
  room_id AS "roomId", starts_at AS "startsAt", ends_at AS "endsAt",
  checked_in_at AS "checkedInAt", checked_out_at AS "checkedOutAt"`;

/**
 * Thao tác tại quầy trên từng lượt ở. Trùng phòng và hết hạng do PostgreSQL chặn.
 * Bấm lại mà không đổi gì thì trả về trạng thái đang có, không ghi nhật ký.
 *
 * Giờ nhận, trả phòng dùng clock_timestamp() chứ không dùng now(): now() là lúc mở
 * transaction, nếu phải chờ khoá thì sẽ sớm hơn lúc khách trước trả phòng.
 */
@Injectable()
export class FrontDeskService {
  private readonly policy = new StaffPolicy();

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly bookings: BookingService,
    private readonly acks: BookingAckService,
  ) {}

  /** Xếp phòng trước, hoặc đổi phòng đã xếp khi khách chưa đến. Được xếp khác hạng. */
  async assignRoom(
    actor: BookingActor,
    bookingRoomId: string,
    roomId: string,
  ): Promise<StayState> {
    return this.change(actor, bookingRoomId, roomId, async (tx, stay) => {
      if (stay.status !== 'reserved') {
        throw new ConflictException('Lượt này không còn chờ xếp phòng');
      }
      // Đang xử lý đơn thì coi như đã nhận, khỏi bắt bấm thêm.
      await this.acks.markAcknowledged(
        tx,
        actor,
        stay.bookingId,
        'room_assigned',
      );
      if (stay.roomId === roomId) return null;
      await tx.query('UPDATE booking_rooms SET room_id = $2 WHERE id = $1', [
        bookingRoomId,
        roomId,
      ]);
      return {
        action: 'booking.room_assigned',
        details: { fromRoomId: stay.roomId, toRoomId: roomId },
      };
    });
  }

  /** Khách đã ghi không đến vẫn nhận được, nếu phòng còn trống và chưa hết giờ đặt. */
  async checkIn(
    actor: BookingActor,
    bookingRoomId: string,
    newRoomId?: string,
  ): Promise<StayState> {
    return this.change(actor, bookingRoomId, newRoomId, async (tx, stay) => {
      const roomId = newRoomId ?? stay.roomId;
      if (stay.status === 'checked_in') {
        if (roomId === stay.roomId) return null;
        throw new ConflictException(
          'Khách đã nhận phòng khác, hãy dùng chuyển phòng',
        );
      }
      if (stay.status !== 'reserved' && stay.status !== 'no_show') {
        throw new ConflictException('Lượt này không còn nhận phòng được');
      }
      if (stay.endsAt <= stay.now) {
        throw new ConflictException(
          'Đã hết giờ đặt, hãy chốt khách không đến rồi tạo lượt mới',
        );
      }
      if (roomId === null) {
        throw new BadRequestException('Chưa xếp phòng, hãy chọn phòng');
      }
      await this.acks.markAcknowledged(tx, actor, stay.bookingId, 'checked_in');
      await tx.query(
        `UPDATE booking_rooms
         SET room_id = $2, status = 'checked_in', checked_in_at = clock_timestamp()
         WHERE id = $1`,
        [bookingRoomId, roomId],
      );
      return {
        action: 'booking.checked_in',
        details: { roomId, fromStatus: stay.status },
      };
    });
  }

  /**
   * Phút dọn tính từ lúc trả thật (câu 103: A; ra sớm vẫn như trước). Ra muộn mà khoảng chiếm
   * phòng dài ra vướng lượt kế tiếp cùng phòng hoặc hết hạng (tính cả khách quá giờ) thì quay
   * lại SAVEPOINT, trả phòng như trước câu 103 (phút dọn từ giờ ra hẹn): việc trả phòng
   * không bao giờ hỏng vì phút dọn. Báo dọn gấp khi đó, trừ khi chỉ vướng lượt `reserved` đã
   * qua hết giờ hẹn mà quầy chưa chốt (`rushSql`). Lệnh trả như cũ chỉ co khoảng chiếm phòng nên không
   * vướng chống trùng hay hết hạng. Giờ trả (kỳ đối soát) luôn là lúc bấm thật.
   * Trigger tự ghi outbox `booking.checked_out` và dòng nhắc "Chưa dọn" (`room_cleaning`).
   */
  async checkOut(
    actor: BookingActor,
    bookingRoomId: string,
  ): Promise<CheckOutState> {
    let rush = false;
    // Chỉ báo dọn gấp khi lượt này còn là nhắc "Chưa dọn" của phòng: gửi lại lệnh trả của lượt
    // từ trước migration (không có nhắc), phòng đã bấm "Đã dọn xong" hay đã có lượt trả sau
    // thì không báo, dù khoảng chiếm phòng ngắn hơn lúc trả + phút dọn.
    const readRush = async (tx: pg.PoolClient) => {
      const { rows } = await tx.query<{ rush: boolean }>(
        `SELECT ${rushSql('br')} AND EXISTS (
           SELECT 1 FROM room_cleaning rc
           WHERE rc.booking_room_id = br.id AND rc.cleaned_at IS NULL
         ) AS rush
         FROM booking_rooms br WHERE br.id = $1`,
        [bookingRoomId],
      );
      rush = rows[0]?.rush ?? false;
    };
    const state = await this.change(
      actor,
      bookingRoomId,
      undefined,
      async (tx, stay) => {
        // Màn hình cũ: báo thành công ở đây thì khách vẫn đang ở phòng mới mà không ai biết.
        if (stay.movedAway) {
          throw new ConflictException(
            'Khách đã chuyển sang phòng khác, hãy tải lại danh sách',
          );
        }
        if (stay.status === 'checked_out') {
          await readRush(tx);
          return null;
        }
        if (stay.status !== 'checked_in') {
          throw new ConflictException('Khách chưa nhận phòng');
        }
        const before = await snapshotTypeBlocks(tx, [bookingRoomId]);
        await tx.query('SAVEPOINT clean_after_checkout');
        try {
          // Dọn 0 phút: không bật cờ, để trả muộn như trước câu 103 (phòng trống từ giờ ra hẹn).
          // Bật cờ khi đó sẽ kéo khoảng chiếm tới lúc trả thật mà không có phút dọn nào.
          await tx.query(
            `UPDATE booking_rooms
             SET status = 'checked_out', checked_out_at = clock_timestamp(),
               clean_after_checkout = cleaning_minutes > 0
             WHERE id = $1`,
            [bookingRoomId],
          );
          await assertTypeCapacity(
            tx,
            actor.hotelId,
            before,
            [bookingRoomId],
            this.bookings.overstayMinutes,
          );
          await tx.query('RELEASE SAVEPOINT clean_after_checkout');
        } catch (error) {
          if (!isTurnoverConflict(error)) throw error;
          await tx.query('ROLLBACK TO SAVEPOINT clean_after_checkout');
          await tx.query(
            `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = clock_timestamp()
             WHERE id = $1`,
            [bookingRoomId],
          );
        }
        await readRush(tx);
        return {
          action: 'booking.checked_out',
          details: {
            roomId: stay.roomId,
            overdue: stay.endsAt < stay.now,
            cleaningRush: rush,
          },
          // Lệnh trả như cũ chỉ nhả phòng; lệnh trả có phút dọn đã kiểm ở trên.
          capacityChecked: true,
        };
      },
    );
    return { ...state, cleaningRush: rush };
  }

  /** `endsAt` là giờ ra mới, không phải số giờ thêm: bấm hai lần không cộng hai lần. */
  async extend(
    actor: BookingActor,
    bookingRoomId: string,
    endsAt: Date,
  ): Promise<StayState> {
    return this.change(actor, bookingRoomId, undefined, async (tx, stay) => {
      if (stay.status !== 'checked_in') {
        throw new ConflictException('Chỉ gia hạn được khách đang ở');
      }
      if (endsAt.getTime() === stay.endsAt.getTime()) return null;
      if (endsAt < stay.endsAt) {
        throw new BadRequestException(
          'Giờ ra mới phải sau giờ ra hiện tại. Khách ra sớm thì bấm trả phòng',
        );
      }
      if (endsAt <= stay.now) {
        throw new BadRequestException('Giờ ra mới phải sau bây giờ');
      }
      await tx.query('UPDATE booking_rooms SET ends_at = $2 WHERE id = $1', [
        bookingRoomId,
        endsAt,
      ]);
      return {
        action: 'booking.extended',
        details: {
          fromEndsAt: stay.endsAt.toISOString(),
          toEndsAt: endsAt.toISOString(),
        },
      };
    });
  }

  /**
   * Sửa giờ vào/ra dự kiến của lượt đã chốt (đang ở, đã trả, không đến), bắt buộc lý do.
   * Cùng transaction và thứ tự khoá như các thao tác khác: trigger tính lại khoảng chiếm
   * phòng và tồn theo hạng, trùng phòng hoặc hết hạng thì database chặn và không đổi gì.
   * Lượt chưa chốt dùng các thao tác thường. Không sửa phòng, tiền, trạng thái.
   */
  async amendClosedStay(
    actor: BookingActor,
    bookingRoomId: string,
    request: AmendStay,
  ): Promise<StayState> {
    return this.change(actor, bookingRoomId, undefined, async (tx, stay) => {
      if (!CLOSED_STAY_STATUSES.includes(stay.status)) {
        throw new ConflictException(
          'Lượt này chưa chốt, hãy dùng xếp phòng, nhận phòng hoặc gia hạn',
        );
      }
      const startsAt = request.startsAt ?? stay.startsAt;
      const endsAt = request.endsAt ?? stay.endsAt;
      if (
        startsAt.getTime() === stay.startsAt.getTime() &&
        endsAt.getTime() === stay.endsAt.getTime()
      ) {
        return null;
      }
      if (endsAt <= startsAt) {
        throw new BadRequestException('Giờ ra phải sau giờ vào');
      }
      // Kiểm trên giờ đã ghép: schema chỉ thấy được khi gửi cả hai giờ. Lượt đang lưu
      // không thể dài hơn trần (CHECK booking_rooms_max_length), nên chặn ở đây không
      // làm hỏng việc sửa hợp lệ nào mà database cho qua.
      if (!notTooLong({ startsAt, endsAt })) {
        throw new BadRequestException(TOO_LONG);
      }
      if (stay.checkedInAt && endsAt <= stay.checkedInAt) {
        throw new BadRequestException('Giờ ra phải sau giờ nhận phòng thực tế');
      }
      // Khách còn ở mà giờ ra về quá khứ thì phòng bị nhả, bán trùng được.
      if (
        stay.status === 'checked_in' &&
        endsAt.getTime() !== stay.endsAt.getTime() &&
        endsAt <= stay.now
      ) {
        throw new BadRequestException(
          'Khách đang ở: giờ ra mới phải sau bây giờ. Khách ra rồi thì bấm trả phòng',
        );
      }
      // Sửa giờ ra có thể dời đơn sang kỳ khác: cảnh báo cả kỳ trước lẫn kỳ sau khi sửa.
      const before = await readSettlementPeriod(tx, stay.bookingId);
      const endedBefore = checkSettlementPeriod(
        before,
        request.confirmEndedPeriod,
      );
      await tx.query(
        'UPDATE booking_rooms SET starts_at = $2, ends_at = $3 WHERE id = $1',
        [bookingRoomId, startsAt, endsAt],
      );
      const after = await readSettlementPeriod(tx, stay.bookingId);
      const endedAfter = checkSettlementPeriod(
        after,
        request.confirmEndedPeriod,
      );
      return {
        action: 'booking.amended',
        details: {
          status: stay.status,
          reason: request.reason,
          fromStartsAt: stay.startsAt.toISOString(),
          toStartsAt: startsAt.toISOString(),
          fromEndsAt: stay.endsAt.toISOString(),
          toEndsAt: endsAt.toISOString(),
          ...endedBefore,
          ...(endedAfter &&
            after?.from !== before?.from && {
              movedToPeriodFrom: endedAfter.endedPeriodFrom,
              movedToPeriodTo: endedAfter.endedPeriodTo,
            }),
        },
      };
    });
  }

  /**
   * "Khách đã ở xong" (câu 98: A, mục 8): lượt đã xác nhận, giờ ra đã qua mà quầy quên nhận
   * phòng. Chủ, Quản lý chọn phòng khách đã ở và ghi lý do; giờ nhận/trả lấy đúng giờ hẹn của
   * đơn, nên kỳ đối soát, báo cáo ngày theo giờ ra hẹn chứ không theo lúc bấm. Kỳ đã qua thì
   * hỏi xác nhận, kỳ đã khoá thì chặn (trigger cũng chặn).
   *
   * Một lệnh UPDATE reserved -> checked_out (trigger `booking_rooms_guard` chỉ cho đúng đường
   * này): trigger tự ghi outbox `booking.checked_out`, tính lại tồn phòng; ràng buộc chống
   * trùng chặn phòng đã có lượt khác. Ở đây kiểm thêm khách thật đã ở trong phòng (ra muộn
   * hơn giờ hẹn thì khoảng chiếm phòng của họ không kéo dài). Không đụng tiền, không gửi
   * thông báo cho khách. Đơn còn chờ "Nhận đơn" thì đóng dòng chờ, không ghi người bấm là
   * người đã nhận (số đo 60 giây vẫn tính là chưa ai nhận, như trước khi bấm).
   */
  async completeMissedStay(
    actor: StaffUser,
    bookingRoomId: string,
    request: CompleteStay,
  ): Promise<StayState> {
    const authorize = async (tx: pg.PoolClient) => {
      if (!this.policy.completeMissedStays(await lockActor(tx, actor))) {
        throw new ForbiddenException(
          'Chỉ Chủ, Quản lý chốt được khách đã ở xong',
        );
      }
    };
    return this.change(
      { hotelId: actor.hotelId, staffId: actor.id },
      bookingRoomId,
      request.roomId,
      async (tx, stay) => {
        // Bấm lại sau lỗi mạng: lần trước đã ghi đúng như thế này.
        if (
          stay.status === 'checked_out' &&
          stay.roomId === request.roomId &&
          stay.checkedInAt?.getTime() === stay.startsAt.getTime() &&
          stay.checkedOutAt?.getTime() === stay.endsAt.getTime()
        ) {
          return null;
        }
        if (stay.status !== 'reserved') {
          throw new ConflictException(
            stay.status === 'no_show'
              ? 'Lượt đã chốt không đến, không dùng "Khách đã ở xong" được'
              : 'Lượt này đã chốt, không dùng "Khách đã ở xong" được',
          );
        }
        if (stay.endsAt > stay.now) {
          throw new ConflictException(
            'Chưa tới giờ ra của đơn. Khách đang ở thì bấm Check-in',
          );
        }
        // Khách khác thật sự ở trong phòng (giờ nhận tới giờ trả thật, chưa trả thì tới nay)
        // chồng lên giờ của đơn. Hạng của phòng đang bị khoá nên nhận phòng, chốt khác vào
        // cùng phòng chờ sau câu này.
        const { rowCount } = await tx.query(
          `SELECT 1 FROM booking_rooms
           WHERE room_id = $1 AND id <> $2 AND status IN ('checked_in', 'checked_out')
             AND tstzrange(checked_in_at, COALESCE(checked_out_at, 'infinity'), '[)')
               && tstzrange($3, $4, '[)')
           LIMIT 1`,
          [request.roomId, bookingRoomId, stay.startsAt, stay.endsAt],
        );
        if (rowCount) {
          throw new ConflictException(
            'Phòng này có khách khác ở trong giờ của đơn, hãy chọn phòng khác',
          );
        }
        // Báo trước khi ghi để có tên kỳ: đổi số của kỳ đã khoá thì trigger cũng chặn. Ngày
        // ra của đơn không đổi (checked_out_at = ends_at) nên đọc trước hay sau đều như nhau.
        const endedPeriod = checkSettlementPeriod(
          await readNewBookingPeriod(tx, stay.bookingId),
          request.confirmEndedPeriod,
        );
        // Đang khoá dòng bookings (lockStay): đúng thứ tự khoá với booking_acks.
        const { rowCount: ackClosed } = await tx.query(
          `UPDATE booking_acks SET status = 'closed'
           WHERE booking_id = $1 AND status = 'waiting'`,
          [stay.bookingId],
        );
        await tx.query(
          `UPDATE booking_rooms
           SET room_id = $2, status = 'checked_out',
             checked_in_at = starts_at, checked_out_at = ends_at
           WHERE id = $1`,
          [bookingRoomId, request.roomId],
        );
        return {
          action: 'booking.stay_completed',
          details: {
            reason: request.reason,
            roomId: request.roomId,
            fromRoomId: stay.roomId,
            startsAt: stay.startsAt.toISOString(),
            endsAt: stay.endsAt.toISOString(),
            ackClosed: Boolean(ackClosed),
            ...endedPeriod,
          },
        };
      },
      authorize,
    );
  }

  /** Lễ tân tự chốt, từ giờ hẹn trở đi. Phòng được nhả ngay. */
  async markNoShow(
    actor: BookingActor,
    bookingRoomId: string,
  ): Promise<StayState> {
    return this.change(actor, bookingRoomId, undefined, async (tx, stay) => {
      if (stay.status === 'no_show') return null;
      if (stay.status !== 'reserved') {
        throw new ConflictException('Lượt này không còn chờ khách');
      }
      if (stay.now < stay.startsAt) {
        throw new ConflictException('Chưa tới giờ khách hẹn');
      }
      await this.acks.markAcknowledged(tx, actor, stay.bookingId, 'no_show');
      await tx.query(
        `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
        [bookingRoomId],
      );
      return { action: 'booking.no_show', details: { roomId: stay.roomId } };
    });
  }

  /** Khách vào thẳng quầy: tạo booking đã xác nhận và nhận phòng, lỗi thì không để lại gì. */
  async walkIn(
    actor: BookingActor,
    request: WalkIn,
  ): Promise<{ bookingId: string; code: string; bookingRoomId: string }> {
    await this.bookings.releaseExpiredHolds(actor.hotelId);
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        await this.lockRoomTypes(tx, actor.hotelId, [request.roomId]);
        const { rows: rooms } = await tx.query<{
          roomTypeId: string;
          now: Date;
        }>(
          `SELECT room_type_id AS "roomTypeId", clock_timestamp() AS now
           FROM rooms WHERE id = $1 AND hotel_id = $2`,
          [request.roomId, actor.hotelId],
        );
        if (rooms.length === 0) {
          throw new BadRequestException(UNKNOWN_REFERENCE);
        }
        if (request.endsAt <= rooms[0].now) {
          throw new BadRequestException('Giờ ra phải sau bây giờ');
        }
        const { rows: booked } = await tx.query<{
          bookingId: string;
          code: string;
        }>(
          `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status)
           VALUES ($1, 'walk_in', $2, 'confirmed') RETURNING id AS "bookingId", code`,
          [actor.hotelId, request.guestNickname ?? null],
        );
        const { rows: stays } = await tx.query<{ bookingRoomId: string }>(
          `INSERT INTO booking_rooms
             (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
           VALUES ($1, $2, $3, $4, $5, clock_timestamp(), $6)
           RETURNING id AS "bookingRoomId"`,
          [
            actor.hotelId,
            booked[0].bookingId,
            rooms[0].roomTypeId,
            request.roomId,
            request.stayType,
            request.endsAt,
          ],
        );
        // Lượt ở luôn phải bắt đầu từ 'reserved' rồi mới nhận phòng.
        await tx.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at
           WHERE id = $1`,
          [stays[0].bookingRoomId],
        );
        await assertTypeCapacity(
          tx,
          actor.hotelId,
          EMPTY_TYPE_BLOCKS,
          [stays[0].bookingRoomId],
          this.bookings.overstayMinutes,
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.staffId,
          action: 'booking.walk_in',
          target: { type: 'booking', id: booked[0].bookingId },
          details: {
            bookingRoomId: stays[0].bookingRoomId,
            roomId: request.roomId,
            stayType: request.stayType,
          },
        });
        return { ...booked[0], ...stays[0] };
      }),
    );
  }

  /**
   * `work` trả về dòng nhật ký, hoặc null nếu không có gì thay đổi. `authorize` (nếu có) chạy
   * đầu tiên trong transaction, trước mọi khoá khác: `lockActor` phải khoá nhân viên trước
   * `bookings`.
   */
  private async change(
    actor: BookingActor,
    bookingRoomId: string,
    newRoomId: string | undefined,
    work: (tx: pg.PoolClient, stay: LockedStay) => Promise<Change | null>,
    authorize?: (tx: pg.PoolClient) => Promise<void>,
  ): Promise<StayState> {
    // Giữ chỗ đã hết 10 phút không được chặn khách đang đứng ở quầy.
    await this.bookings.releaseExpiredHolds(actor.hotelId);
    return translateErrors(() =>
      this.db.transaction(async (tx) => {
        await authorize?.(tx);
        const stay = await this.lockStay(
          tx,
          actor.hotelId,
          bookingRoomId,
          newRoomId,
        );
        const before = await snapshotTypeBlocks(tx, [bookingRoomId]);
        const change = await work(tx, stay);
        if (change) {
          // Nhận phòng sớm, xếp khác hạng, gia hạn, sửa giờ: phần bán thêm phải còn chỗ
          // sau khi trừ phòng khách quá giờ. Không đến thì chỉ nhả, không chặn. Trả phòng tự
          // kiểm phần phút dọn sau lúc trả (`capacityChecked`), không được hỏng ở đây.
          if (!change.capacityChecked) {
            await assertTypeCapacity(
              tx,
              actor.hotelId,
              before,
              [bookingRoomId],
              this.bookings.overstayMinutes,
            );
          }
          await this.audit.record(tx, {
            hotelId: actor.hotelId,
            actorId: actor.staffId,
            action: change.action,
            target: { type: 'booking', id: stay.bookingId },
            details: { bookingRoomId, ...change.details },
          });
        }
        const { rows } = await tx.query<StayState>(
          `SELECT ${STAY_COLUMNS} FROM booking_rooms WHERE id = $1`,
          [bookingRoomId],
        );
        return rows[0];
      }),
    );
  }

  /**
   * Thứ tự khoá: bookings -> booking_rooms -> room_types. Đổi thứ tự sẽ gây deadlock.
   * booking_acks chỉ được đụng khi đã khoá bookings, nên đứng ở đâu sau đó cũng được.
   */
  private async lockStay(
    tx: pg.PoolClient,
    hotelId: string,
    bookingRoomId: string,
    newRoomId?: string,
  ): Promise<LockedStay> {
    const { rows: bookings } = await tx.query<{ status: BookingStatus }>(
      `SELECT status FROM bookings
       WHERE id = (SELECT booking_id FROM booking_rooms WHERE id = $1 AND hotel_id = $2)
       FOR UPDATE`,
      [bookingRoomId, hotelId],
    );
    if (bookings.length === 0) {
      throw new NotFoundException('Không tìm thấy lượt ở');
    }
    if (bookings[0].status !== 'confirmed') {
      throw new ConflictException(
        bookings[0].status === 'held'
          ? 'Booking chưa được xác nhận'
          : 'Booking đã huỷ hoặc hết hạn giữ chỗ',
      );
    }
    const { rows: locked } = await tx.query<StayState>(
      `SELECT ${STAY_COLUMNS} FROM booking_rooms WHERE id = $1 FOR UPDATE`,
      [bookingRoomId],
    );
    if (newRoomId !== undefined) {
      const { rowCount } = await tx.query(
        'SELECT 1 FROM rooms WHERE id = $1 AND hotel_id = $2',
        [newRoomId, hotelId],
      );
      if (rowCount === 0) throw new BadRequestException(UNKNOWN_REFERENCE);
    }
    await this.lockRoomTypes(
      tx,
      hotelId,
      [locked[0].roomId, newRoomId ?? null],
      bookingRoomId,
    );
    const { rows: extra } = await tx.query<{ movedAway: boolean; now: Date }>(
      `SELECT EXISTS (SELECT 1 FROM booking_rooms WHERE moved_from_id = $1) AS "movedAway",
         clock_timestamp() AS now`,
      [bookingRoomId],
    );
    return { ...locked[0], ...extra[0] };
  }

  /**
   * Khoá hạng của các phòng liên quan và hạng đã bán, theo thứ tự id. Nhờ vậy các thao tác
   * đụng cùng phòng xếp hàng chờ nhau, không chờ vòng ở ràng buộc chống trùng phòng.
   */
  private async lockRoomTypes(
    tx: pg.PoolClient,
    hotelId: string,
    roomIds: (string | null)[],
    bookingRoomId: string | null = null,
  ): Promise<void> {
    const { rows } = await tx.query<{ id: string }>(
      `SELECT id FROM room_types WHERE id IN (
         SELECT room_type_id FROM rooms WHERE id = ANY ($1::uuid[]) AND hotel_id = $2
         UNION
         SELECT room_type_id FROM booking_rooms WHERE id = $3
       )
       ORDER BY id FOR NO KEY UPDATE`,
      [roomIds, hotelId, bookingRoomId],
    );
    // Truy vấn con đọc hạng của phòng trước lúc chờ khoá, không đọc lại khi có khoá. Đổi hạng
    // vừa xong trong lúc chờ thì mình đang giữ hạng cũ: đọc lại, khác thì báo thử lại.
    const { rowCount } = await tx.query(
      `SELECT 1 FROM rooms WHERE id = ANY ($1::uuid[]) AND hotel_id = $2
         AND room_type_id <> ALL ($3::uuid[])`,
      [roomIds, hotelId, rows.map((r) => r.id)],
    );
    if (rowCount) throw roomChanged();
  }
}
