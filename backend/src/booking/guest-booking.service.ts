import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import pg from 'pg';
import { type AuditAction, AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  BOOKING_RULES_SELECT,
  type BookingRules,
} from '../hotel/booking-rules.js';
import {
  invalidWindow,
  NO_CHECKIN_CODE,
  translateErrors,
} from './booking.errors.js';
import {
  BookingService,
  type BookingStatus,
  HOLD_MINUTES,
  type StayStatus,
  type StayType,
} from './booking.service.js';
import type { GuestHold } from './guest.schemas.js';
import { ELIGIBLE_HOTEL, hotelNotFound } from './guest-hotel.js';
import {
  readMaxUpcoming,
  tooManyBookings,
  UPCOMING_COUNT,
} from './guest-booking-limit.js';
import {
  NO_SHOW_COUNT,
  type NoShowLimit,
  readNoShowLimit,
} from './guest-no-show.js';
import {
  GuestVerifier,
  markDepositRefund,
  type PassedProof,
  readGuestVerification,
} from './guest-verification.js';
import { isGuestWindow } from './guest-window.js';
import { assertTypeCapacity, EMPTY_TYPE_BLOCKS } from './overstay.js';
import { effectiveRate, RATE_RULES_JSON, type RateRule } from './rate-rule.js';
import { quoteVnd, ROOM_RATE_JSON, type RoomRate } from './room-rate.js';
import { assertGuestSaleable } from './sale-limits.js';

/** Trần kỹ thuật cho một lần tải, không phải quy định. */
const LIST_LIMIT = 100;

export interface GuestHoldView {
  holdId: string;
  expiresAt: Date;
  /** Để app đếm ngược đúng khi giờ máy khách lệch. */
  serverTime: Date;
  /** Giá chụp lúc giữ chỗ, xác nhận giữ nguyên. null: hạng chưa có giá lúc giữ. */
  priceVnd: number | null;
}

export interface GuestBookingView {
  id: string;
  code: string;
  checkinCode: string;
  hotelId: string;
  hotelName: string;
  /** Tên khu vực của khách sạn. null: khách sạn chưa gán khu vực. */
  areaName: string | null;
  /** Địa chỉ và toạ độ khách sạn để khách tìm đường. null: chưa nhập. */
  hotelAddress: string | null;
  hotelLat: number | null;
  hotelLng: number | null;
  /** Số công khai của khách sạn, chỉ gồm chữ số. null: chưa nhập. */
  hotelPhone: string | null;
  roomTypeId: string;
  roomTypeName: string;
  stayType: StayType;
  startsAt: Date;
  endsAt: Date;
  priceVnd: number | null;
  nickname: string | null;
  status: BookingStatus;
  stayStatus: StayStatus;
}

interface OwnBooking {
  hotelId: string;
  status: BookingStatus;
  overdue: boolean;
  wasConfirmed: boolean;
}

/** `errorCode` không đổi, để app không phải đọc câu chữ. */
const holdExpired = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Đã hết thời gian giữ chỗ',
    errorCode: 'hold_expired',
  });
const notCancellable = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Đơn này không huỷ được nữa',
    errorCode: 'not_cancellable',
  });

async function guestErrors<T>(work: () => Promise<T>): Promise<T> {
  try {
    return await translateErrors(work);
  } catch (error) {
    const cause = (error as Error).cause;
    if (cause instanceof pg.DatabaseError) {
      if (cause.constraint === 'room_availability_capacity') {
        throw new ConflictException({
          statusCode: 409,
          message: 'Hạng phòng đã hết trong khung giờ này',
          errorCode: 'sold_out',
        });
      }
      if (cause.constraint === NO_CHECKIN_CODE) {
        // Chỗ vẫn đang giữ, app gọi xác nhận lại được.
        throw new ServiceUnavailableException({
          statusCode: 503,
          message: 'Chưa cấp được mã check-in, hãy thử lại',
          errorCode: 'checkin_code_unavailable',
        });
      }
      if (cause.constraint === 'bookings_nickname_no_phone') {
        throw new BadRequestException({
          statusCode: 400,
          message: 'Biệt danh không được chứa số điện thoại',
          errorCode: 'invalid_nickname',
        });
      }
    }
    throw error;
  }
}

/**
 * Đơn của khách đặt trên app. Mọi truy vấn lọc theo bản băm mã máy: đơn của mã khác coi
 * như không có. Nhật ký ghi không có người thao tác, không kèm mã máy hay biệt danh.
 */
@Injectable()
export class GuestBookingService {
  private readonly noShowLimit: NoShowLimit = readNoShowLimit(process.env);
  private readonly maxUpcoming = readMaxUpcoming(process.env);
  /** Mặc định `off`: máy bị chặn nhận 403 như trước. Xem `guest-verification.ts`. */
  private readonly verifier = new GuestVerifier(
    readGuestVerification(process.env),
  );

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly bookings: BookingService,
  ) {}

  /**
   * Giữ một phòng 10 phút. Mỗi máy chỉ có MỘT chỗ đang giữ: giữ y hệt thì trả lại chỗ
   * cũ (app gửi lại khi mất mạng), giữ chỗ khác thì nhả chỗ cũ trong cùng transaction,
   * nên chỗ mới thất bại thì chỗ cũ vẫn còn. `proof`: bằng chứng cọc/OTP, chỉ dùng khi
   * bật `GUEST_VERIFICATION_MODE` và máy đang bị chặn.
   */
  async hold(
    device: Buffer,
    request: GuestHold,
    proof?: string,
  ): Promise<GuestHoldView> {
    const hotels = await this.db.query<{
      timezone: string;
      now: Date;
      eligible: boolean;
      rules: BookingRules;
    }>(
      `SELECT h.timezone, now() AS now, (${ELIGIBLE_HOTEL}) AS eligible,
         ${BOOKING_RULES_SELECT} AS rules
       FROM hotels h WHERE h.id = $1`,
      [request.hotelId],
    );
    if (hotels.length === 0) throw hotelNotFound();
    const { stayType, startsAt, endsAt } = request;
    const { timezone, now, eligible, rules } = hotels[0];
    await this.bookings.releaseExpiredHolds(request.hotelId);
    // Gửi lại đúng chỗ đang giữ thì không cần bằng chứng (transaction dưới trả lại chỗ cũ
    // mà không tra kết quả kiểm), nên không gọi nhà cung cấp, không tốn lần thử. Chỉ là
    // đoán trước, không khoá: chỗ cũ vừa hết hạn hay vừa đổi thì transaction không thấy
    // chỗ cũ, máy bị chặn nhận 403 (`verification_required`) như thiếu bằng chứng, gửi
    // lại thì được kiểm bình thường. Không bao giờ để bằng chứng chưa kiểm lọt qua.
    const resend =
      proof !== undefined &&
      (
        await this.db.query<{ same: boolean }>(
          `SELECT EXISTS (
             SELECT 1 FROM bookings b JOIN booking_rooms br ON br.booking_id = b.id
             WHERE b.device_hash = $1 AND b.status = 'held'
               AND b.hold_expires_at > clock_timestamp()
               AND br.room_type_id = $2 AND br.stay_type = $3
               AND br.starts_at = $4 AND br.ends_at = $5
           ) AS same`,
          [device, request.roomTypeId, stayType, startsAt, endsAt],
        )
      )[0].same;
    // Kiểm cọc/OTP với bên ngoài ở đây, trước khi khoá: trong transaction chỉ tra kết quả.
    const checked = await this.verifier.check(
      this.db,
      this.noShowLimit,
      device,
      request.hotelId,
      resend ? undefined : proof,
    );

    return guestErrors(() =>
      this.db.transaction(async (tx) => {
        // Hai request cùng lúc của một máy xếp hàng ở đây, không tạo ra hai chỗ giữ.
        await tx.query(
          `SELECT pg_advisory_xact_lock(hashtextextended(encode($1, 'hex'), 0))`,
          [device],
        );
        const { rows: held } = await tx.query<{
          id: string;
          hotelId: string;
          expiresAt: Date;
          same: boolean;
        }>(
          `SELECT b.id, b.hotel_id AS "hotelId", b.hold_expires_at AS "expiresAt",
             b.hold_expires_at > clock_timestamp() AND EXISTS (
               SELECT 1 FROM booking_rooms br
               WHERE br.booking_id = b.id AND br.room_type_id = $2 AND br.stay_type = $3
                 AND br.starts_at = $4 AND br.ends_at = $5
             ) AS same
           FROM bookings b
           WHERE b.device_hash = $1 AND b.status = 'held'
           ORDER BY b.id FOR UPDATE OF b`,
          [device, request.roomTypeId, stayType, startsAt, endsAt],
        );
        const same = held.find((booking) => booking.same);
        if (same) return this.holdView(tx, same.id, same.expiresAt);
        // Kiểm sau khi tìm chỗ cũ: app gửi lại đúng chỗ đang giữ thì vẫn nhận lại chỗ đó,
        // dù khách sạn vừa siết quy tắc nhận khách, thôi nhận đặt hay máy vừa bị chặn vì
        // không đến. Chỗ mới thì không, và chỗ cũ vẫn còn nguyên.
        if (!isGuestWindow(stayType, startsAt, endsAt, now, timezone, rules)) {
          throw invalidWindow();
        }
        if (!eligible) throw hotelNotFound();
        // Mỗi máy chỉ có một chỗ đang giữ nên chặn ở đây là đủ: xác nhận xong mới giữ tiếp được.
        if (this.maxUpcoming > 0) {
          const { rows: upcoming } = await tx.query<{ n: number }>(
            UPCOMING_COUNT,
            [device],
          );
          if (upcoming[0].n >= this.maxUpcoming) {
            throw tooManyBookings(upcoming[0].n);
          }
        }
        let passed: PassedProof | undefined;
        if (this.noShowLimit.count > 0) {
          const { rows: noShows } = await tx.query<{ n: number }>(
            NO_SHOW_COUNT,
            [device, this.noShowLimit.days],
          );
          if (noShows[0].n >= this.noShowLimit.count) {
            passed = this.verifier.require(checked);
          }
        }

        const ids = held.map((booking) => booking.id);
        // Khoá cả hạng cũ lẫn hạng mới một lượt theo thứ tự id, tránh deadlock. Luôn khoá
        // hạng mới TRƯỚC khi tạo đơn: xếp hàng với khoá phòng và nhập số mở bán
        // (sale-limits.ts), để "đơn tạo sau lúc nhập" là đơn lấy được khoá sau.
        await tx.query(
          `SELECT 1 FROM room_types WHERE id IN (
             SELECT room_type_id FROM booking_rooms WHERE booking_id = ANY ($1::uuid[])
             UNION SELECT $2::uuid
           )
           ORDER BY id FOR NO KEY UPDATE`,
          [ids, request.roomTypeId],
        );
        if (held.length > 0) {
          await tx.query(
            `UPDATE bookings SET status = 'expired' WHERE id = ANY ($1)`,
            [ids],
          );
          for (const old of held) {
            await this.record(tx, old.hotelId, old.id, 'booking.cancelled', {
              fromStatus: 'held',
            });
          }
        }

        // Chụp giá đang hiện cho khách (cùng cách tính với tìm phòng), kể cả giá
        // riêng theo ngày, thứ, khung giờ. Hạng chưa có giá thì null.
        const { rows: rates } = await tx.query<{
          rate: RoomRate | null;
          rules: RateRule[];
        }>(
          `SELECT ${ROOM_RATE_JSON} AS rate, ${RATE_RULES_JSON} AS rules
           FROM room_types rt WHERE rt.id = $1 AND rt.hotel_id = $2`,
          [request.roomTypeId, request.hotelId],
        );
        const rate = rates[0]
          ? effectiveRate(rates[0].rate, rates[0].rules, startsAt, timezone)
          : null;
        const quoted = rate && quoteVnd(rate, stayType, startsAt, endsAt);
        const { rows } = await tx.query<{ id: string; expiresAt: Date }>(
          // needs_ack: quầy phải bấm nhận đơn này. Máy chủ tự đặt, không nhận từ app.
          // created_at lấy giờ SAU khi đã khoá hạng (không phải giờ mở transaction), để so
          // đúng với mốc lúc nhập số mở bán (sale_cap_left).
          `INSERT INTO bookings
             (hotel_id, channel_code, status, hold_expires_at, device_hash, needs_ack,
              quoted_price_vnd, created_at)
           VALUES ($1, 'direct', 'held', now() + make_interval(mins => $2), $3, true, $4,
             clock_timestamp())
           RETURNING id, hold_expires_at AS "expiresAt"`,
          [request.hotelId, HOLD_MINUTES, device, quoted],
        );
        if (passed) await this.verifier.consume(tx, passed, rows[0].id);
        const { rows: stay } = await tx.query<{ id: string }>(
          `INSERT INTO booking_rooms
             (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
           VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
          [
            request.hotelId,
            rows[0].id,
            request.roomTypeId,
            stayType,
            startsAt,
            endsAt,
          ],
        );
        await assertTypeCapacity(
          tx,
          request.hotelId,
          EMPTY_TYPE_BLOCKS,
          [stay[0].id],
          this.bookings.overstayMinutes,
        );
        // Khoá phòng và số phòng mở bán chỉ chặn đơn mới của app (sale-limits.ts).
        await assertGuestSaleable(
          tx,
          request.hotelId,
          [stay[0].id],
          this.bookings.overstayMinutes,
        );
        await this.record(tx, request.hotelId, rows[0].id, 'booking.held', {
          channel: 'direct',
          rooms: 1,
        });
        return this.holdView(tx, rows[0].id, rows[0].expiresAt);
      }),
    );
  }

  /** Nhả chỗ đang giữ. Đã xác nhận, đã nhả hoặc hết hạn thì không làm gì. */
  async release(device: Buffer, bookingId: string): Promise<void> {
    await guestErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockOwn(tx, device, bookingId);
        if (booking.status !== 'held') return;
        await this.bookings.lockRoomTypes(tx, [bookingId]);
        // 'expired' chứ không phải 'cancelled': khách chưa từng đặt đơn này.
        await tx.query(`UPDATE bookings SET status = 'expired' WHERE id = $1`, [
          bookingId,
        ]);
        await this.record(tx, booking.hotelId, bookingId, 'booking.cancelled', {
          fromStatus: 'held',
        });
      }),
    );
  }

  /** Gọi lại được: đã xác nhận thì trả về đơn đang có (kể cả đã huỷ), giữ biệt danh lần đầu. */
  async confirm(
    device: Buffer,
    bookingId: string,
    nickname: string,
  ): Promise<GuestBookingView> {
    await guestErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockOwn(tx, device, bookingId);
        // Từng xác nhận rồi bị huỷ (phản hồi lần đầu bị mất): trả đơn đã huỷ, không phải
        // "hết giờ giữ" làm khách tưởng chưa đặt được.
        if (booking.wasConfirmed) return;
        if (booking.status !== 'held' || booking.overdue) throw holdExpired();
        await this.bookings.lockRoomTypes(tx, [bookingId]);
        await tx.query(
          `UPDATE bookings SET status = 'confirmed', guest_nickname = $2 WHERE id = $1`,
          [bookingId, nickname],
        );
        await this.record(tx, booking.hotelId, bookingId, 'booking.confirmed');
      }),
    );
    return this.view(device, bookingId);
  }

  /**
   * Huỷ đơn đã đặt, gọi lại được. Không huỷ được khi đã nhận phòng, đã chốt không đến
   * hoặc đã qua giờ ra: đó là hạn huỷ (chủ dự án chốt 14/12/2026). Chưa có phí huỷ. Đơn có
   * cọc thì đánh dấu cọc cần hoàn trong cùng transaction (không hoàn tiền thật).
   */
  async cancel(device: Buffer, bookingId: string): Promise<GuestBookingView> {
    await guestErrors(() =>
      this.db.transaction(async (tx) => {
        const booking = await this.lockOwn(tx, device, bookingId);
        if (!booking.wasConfirmed) throw notCancellable();
        if (booking.status === 'cancelled') return;
        // Quầy luôn khoá booking trước khi sửa lượt ở, nên trạng thái không đổi nữa.
        const { rows } = await tx.query<{ open: boolean }>(
          `SELECT bool_and(status = 'reserved') AND max(ends_at) > clock_timestamp() AS open
           FROM booking_rooms WHERE booking_id = $1`,
          [bookingId],
        );
        if (!rows[0].open) throw notCancellable();
        await this.bookings.lockRoomTypes(tx, [bookingId]);
        await tx.query(
          `UPDATE bookings SET status = 'cancelled', cancelled_by = 'guest' WHERE id = $1`,
          [bookingId],
        );
        // Huỷ được tức là còn trong hạn huỷ: cọc (nếu có) cần hoàn đủ.
        await markDepositRefund(tx, bookingId, 'guest_cancelled');
        await this.record(tx, booking.hotelId, bookingId, 'booking.cancelled', {
          fromStatus: 'confirmed',
        });
      }),
    );
    return this.view(device, bookingId);
  }

  /** Đơn đã đặt của máy này, mới nhất trước. Chỗ giữ bỏ ngang không phải là đơn. */
  async list(device: Buffer): Promise<GuestBookingView[]> {
    return this.views(device, null);
  }

  private async view(
    device: Buffer,
    bookingId: string,
  ): Promise<GuestBookingView> {
    const [view] = await this.views(device, bookingId);
    if (!view) throw new NotFoundException('Không tìm thấy đơn');
    return view;
  }

  private async views(
    device: Buffer,
    bookingId: string | null,
  ): Promise<GuestBookingView[]> {
    const rows = await this.db.query<
      Omit<GuestBookingView, 'priceVnd'> & { priceVnd: string | null }
    >(
      // Quầy chuyển phòng thì có nhiều lượt: lấy lượt chưa chuyển đi, giờ vào lấy lượt gốc.
      `SELECT b.id, b.code, b.checkin_code AS "checkinCode",
         h.id AS "hotelId", h.name AS "hotelName", a.name AS "areaName",
         h.address AS "hotelAddress", h.lat AS "hotelLat", h.lng AS "hotelLng",
         h.phone AS "hotelPhone",
         rt.id AS "roomTypeId", rt.name AS "roomTypeName", s.stay_type AS "stayType",
         s.first_start AS "startsAt", s.ends_at AS "endsAt", b.quoted_price_vnd AS "priceVnd",
         b.guest_nickname AS nickname, b.status, s.status AS "stayStatus"
       FROM bookings b
       JOIN hotels h ON h.id = b.hotel_id
       LEFT JOIN areas a ON a.id = h.area_id
       CROSS JOIN LATERAL (
         -- Lượt hiện tại là lượt chưa chuyển đi đâu. Không chọn theo giờ vào: nhận sớm rồi
         -- chuyển phòng trước giờ hẹn thì lượt mới bắt đầu trước lượt cũ (đã trả phòng).
         SELECT br.*,
           min(br.starts_at) FILTER (WHERE br.moved_from_id IS NULL) OVER () AS first_start
         FROM booking_rooms br WHERE br.booking_id = b.id
         ORDER BY EXISTS (SELECT 1 FROM booking_rooms nx WHERE nx.moved_from_id = br.id),
           br.starts_at DESC
         LIMIT 1
       ) s
       JOIN room_types rt ON rt.id = s.room_type_id
       WHERE b.device_hash = $1 AND b.confirmed_at IS NOT NULL
         AND ($2::uuid IS NULL OR b.id = $2)
       ORDER BY b.created_at DESC, b.id
       LIMIT $3`,
      [device, bookingId, LIST_LIMIT],
    );
    return rows.map((row) => ({
      ...row,
      priceVnd: row.priceVnd === null ? null : Number(row.priceVnd),
    }));
  }

  private async holdView(
    tx: pg.PoolClient,
    holdId: string,
    expiresAt: Date,
  ): Promise<GuestHoldView> {
    const { rows } = await tx.query<{ now: Date; priceVnd: string | null }>(
      `SELECT clock_timestamp() AS now, quoted_price_vnd AS "priceVnd"
       FROM bookings WHERE id = $1`,
      [holdId],
    );
    const { now, priceVnd } = rows[0];
    return {
      holdId,
      expiresAt,
      serverTime: now,
      priceVnd: priceVnd === null ? null : Number(priceVnd),
    };
  }

  private async lockOwn(
    tx: pg.PoolClient,
    device: Buffer,
    bookingId: string,
  ): Promise<OwnBooking> {
    const { rows } = await tx.query<OwnBooking>(
      `SELECT hotel_id AS "hotelId", status,
         COALESCE(hold_expires_at <= clock_timestamp(), false) AS overdue,
         confirmed_at IS NOT NULL AS "wasConfirmed"
       FROM bookings WHERE id = $1 AND device_hash = $2 FOR UPDATE`,
      [bookingId, device],
    );
    if (rows.length === 0) throw new NotFoundException('Không tìm thấy đơn');
    return rows[0];
  }

  private record(
    tx: pg.PoolClient,
    hotelId: string,
    bookingId: string,
    action: AuditAction,
    details: Record<string, string | number> = {},
  ): Promise<void> {
    return this.audit.record(tx, {
      hotelId,
      actorId: null,
      action,
      target: { type: 'booking', id: bookingId },
      details: { by: 'guest', ...details },
    });
  }
}
