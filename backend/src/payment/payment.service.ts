import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  checkSettlementPeriod,
  readSettlementPeriod,
  translatePeriodLocked,
} from '../settlement/settlement-period.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { PaymentReviewService } from './payment-review.service.js';
import type {
  BookingPayments,
  BookingPrice,
  CorrectPayment,
  PaymentRow,
  RecordPayment,
  SetPrice,
} from './payment.js';

const bookingMissing = () => new NotFoundException('Không tìm thấy booking');
const notPayable = () =>
  new ConflictException({
    statusCode: 409,
    message:
      'Booking chưa xác nhận hoặc đã hết hạn giữ chỗ, không ghi tiền được',
    errorCode: 'booking_not_payable',
  });
const requestReused = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Mã yêu cầu đã dùng cho một khoản khác',
    errorCode: 'request_id_reused',
  });

// bigint của PostgreSQL về JS là chuỗi; tiền ở đây tối đa cỡ tỷ nên float8 vẫn đúng tuyệt đối.
const PRICE_COLUMNS = `
  list_price_vnd::float8 AS "listPriceVnd",
  hotel_discount_vnd::float8 AS "hotelDiscountVnd",
  channel_discount_vnd::float8 AS "channelDiscountVnd",
  guest_total_vnd::float8 AS "guestTotalVnd"`;
const PAYMENT_COLUMNS = `
  id, kind, method, amount_vnd::float8 AS "amountVnd", corrects_id AS "correctsId",
  request_id AS "requestId", created_at AS "createdAt"`;

/**
 * Trạng thái booking cho phép ghi tiền: giữ chỗ chưa xác nhận và giữ chỗ hết hạn thì không.
 * Chỗ giữ bị bỏ cũng thành `cancelled`, nên còn phải xem đơn đã từng xác nhận (`canTakeMoney`):
 * tiền ghi vào đơn chưa từng xác nhận không nằm trong báo cáo đối soát nào.
 */
const PAYABLE = new Set(['confirmed', 'cancelled']);

type LockedBooking = BookingPrice & { status: string; wasConfirmed: boolean };
const canTakeMoney = (b: LockedBooking) =>
  PAYABLE.has(b.status) && b.wasConfirmed;

/**
 * Quầy ghi giá thật và khoản khách sạn thu (tiền mặt, chuyển khoản, thu thêm). Bảng
 * `payments` chỉ thêm; hoàn hoặc sửa bớt là một dòng âm trỏ về khoản gốc. Khoản `banking`
 * gốc vào hàng chờ duyệt (mục 3, `PaymentReviewService`) trong cùng transaction.
 *
 * Thứ tự khoá: nhân viên (`lockActor`), `bookings` (rồi mới tới các bảng khác, như code đổi
 * trạng thái lượt ở), dòng duyệt. Luôn lọc theo khách sạn của người đăng nhập.
 */
@Injectable()
export class PaymentService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly reviews: PaymentReviewService,
  ) {}

  private readonly policy = new StaffPolicy();

  async list(actor: StaffUser, bookingId: string): Promise<BookingPayments> {
    const [price] = await this.db.query<BookingPrice>(
      `SELECT ${PRICE_COLUMNS} FROM bookings WHERE id = $1 AND hotel_id = $2`,
      [bookingId, actor.hotelId],
    );
    if (!price) throw bookingMissing();
    const payments = await this.db.query<PaymentRow>(
      `SELECT ${PAYMENT_COLUMNS} FROM payments
       WHERE booking_id = $1 AND hotel_id = $2 ORDER BY created_at, id`,
      [bookingId, actor.hotelId],
    );
    const sum = (kind: string) =>
      payments
        .filter((p) => p.kind === kind)
        .reduce((total, p) => total + p.amountVnd, 0);
    return {
      price,
      payments,
      collected: { bookingVnd: sum('booking'), extraVnd: sum('extra') },
    };
  }

  /** Ghi đè cả ba số. Không đổi gì thì không ghi nhật ký. */
  setPrice(
    actor: StaffUser,
    bookingId: string,
    input: SetPrice,
  ): Promise<BookingPrice> {
    return this.write(actor, async (tx, current) => {
      const before = await this.lockBooking(tx, bookingId, actor);
      if (!canTakeMoney(before)) throw notPayable();
      // Kiểm dưới khoá booking: ghi thu cũng khoá dòng này trước, nên không đua được.
      if (!this.policy.editLockedPrice(current)) {
        const { rows: paid } = await tx.query(
          'SELECT 1 FROM payments WHERE booking_id = $1 AND hotel_id = $2 LIMIT 1',
          [bookingId, actor.hotelId],
        );
        if (before.status === 'cancelled' || paid.length > 0) {
          throw new ForbiddenException({
            statusCode: 403,
            message:
              'Booking đã huỷ hoặc đã có khoản thu: chỉ Chủ hoặc Quản lý được sửa giá',
            errorCode: 'price_locked',
          });
        }
      }
      // Trước khi so `expected`: gửi lại lệnh đã ghi (mất phản hồi) vẫn thành công.
      if (samePrice(before, input)) return priceOf(before);
      if (input.expected && !samePrice(before, input.expected)) {
        throw new ConflictException({
          statusCode: 409,
          message: 'Giá vừa được sửa từ nơi khác. Xem giá mới rồi nhập lại',
          errorCode: 'price_changed',
        });
      }
      const endedPeriod = checkSettlementPeriod(
        await readSettlementPeriod(tx, bookingId),
        input.confirmEndedPeriod,
      );
      const { rows } = await tx.query<BookingPrice>(
        `UPDATE bookings SET list_price_vnd = $3, hotel_discount_vnd = $4,
           channel_discount_vnd = $5
         WHERE id = $1 AND hotel_id = $2 RETURNING ${PRICE_COLUMNS}`,
        [
          bookingId,
          actor.hotelId,
          input.listPriceVnd,
          input.hotelDiscountVnd,
          input.channelDiscountVnd,
        ],
      );
      const after = rows[0];
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'booking.price_updated',
        target: { type: 'booking', id: bookingId },
        details: {
          listPriceVndFrom: before.listPriceVnd,
          listPriceVndTo: after.listPriceVnd,
          hotelDiscountVndFrom: before.hotelDiscountVnd,
          hotelDiscountVndTo: after.hotelDiscountVnd,
          channelDiscountVndFrom: before.channelDiscountVnd,
          channelDiscountVndTo: after.channelDiscountVnd,
          ...endedPeriod,
        },
      });
      return after;
    });
  }

  record(
    actor: StaffUser,
    bookingId: string,
    input: RecordPayment,
  ): Promise<PaymentRow> {
    return this.write(actor, async (tx) => {
      const booking = await this.lockBooking(tx, bookingId, actor);
      const existing = await this.findRequest(tx, actor, input.requestId);
      if (existing) {
        const same =
          existing.bookingId === bookingId &&
          existing.correctsId === null &&
          existing.kind === input.kind &&
          existing.method === input.method &&
          existing.amountVnd === input.amountVnd;
        if (!same) throw requestReused();
        return strip(existing);
      }
      if (!canTakeMoney(booking)) throw notPayable();
      const endedPeriod = checkSettlementPeriod(
        await readSettlementPeriod(tx, bookingId),
        input.confirmEndedPeriod,
      );
      const row = await this.insert(tx, actor, bookingId, {
        requestId: input.requestId,
        kind: input.kind,
        method: input.method,
        amountVnd: input.amountVnd,
        correctsId: null,
      });
      const reviewStatus = await this.reviews.onRecorded(
        tx,
        actor.hotelId,
        bookingId,
        row,
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'payment.recorded',
        target: { type: 'booking', id: bookingId },
        details: {
          paymentId: row.id,
          kind: row.kind,
          method: row.method,
          amountVnd: row.amountVnd,
          ...(reviewStatus ? { reviewStatus } : {}),
          ...endedPeriod,
        },
      });
      return row;
    });
  }

  /** Hoàn/sửa bớt khoản đã ghi. Database chặn hoàn quá số đã thu của khoản gốc. */
  correct(
    actor: StaffUser,
    bookingId: string,
    input: CorrectPayment,
  ): Promise<PaymentRow> {
    return this.write(actor, async (tx) => {
      await this.lockBooking(tx, bookingId, actor);
      const existing = await this.findRequest(tx, actor, input.requestId);
      if (existing) {
        const same =
          existing.bookingId === bookingId &&
          existing.correctsId === input.correctsId &&
          existing.method === input.method &&
          existing.amountVnd === -input.amountVnd;
        if (!same) throw requestReused();
        return strip(existing);
      }
      const { rows: originals } = await tx.query<{
        kind: PaymentRow['kind'];
        amountVnd: number;
      }>(
        `SELECT kind, amount_vnd::float8 AS "amountVnd" FROM payments
         WHERE id = $1 AND booking_id = $2 AND hotel_id = $3`,
        [input.correctsId, bookingId, actor.hotelId],
      );
      const original = originals[0];
      if (!original)
        throw new NotFoundException('Không tìm thấy khoản thu gốc');
      if (original.amountVnd < 0) {
        throw new BadRequestException(
          'Chỉ sửa được khoản thu gốc, không sửa dòng điều chỉnh',
        );
      }
      const endedPeriod = checkSettlementPeriod(
        await readSettlementPeriod(tx, bookingId),
        input.confirmEndedPeriod,
      );
      let row: PaymentRow;
      try {
        row = await this.insert(tx, actor, bookingId, {
          requestId: input.requestId,
          kind: original.kind,
          method: input.method,
          amountVnd: -input.amountVnd,
          correctsId: input.correctsId,
        });
      } catch (error) {
        if (
          error instanceof pg.DatabaseError &&
          error.constraint === 'payments_over_corrected'
        ) {
          throw new ConflictException(
            {
              statusCode: 409,
              message: 'Số hoàn/sửa vượt quá số đã thu của khoản này',
              errorCode: 'over_corrected',
            },
            { cause: error },
          );
        }
        throw error;
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'payment.corrected',
        target: { type: 'booking', id: bookingId },
        details: {
          paymentId: row.id,
          correctsId: input.correctsId,
          kind: row.kind,
          method: row.method,
          amountVnd: row.amountVnd,
          ...endedPeriod,
        },
      });
      await this.reviews.onCorrected(tx, actor, bookingId, row);
      return row;
    });
  }

  /**
   * Người vừa bị khoá hay hạ quyền không ghi nốt được (tự đăng xuất: xem `lockActor`):
   * `current` là quyền vừa đọc lại. Kỳ bị khoá giữa lúc đang ghi thì trigger trong database
   * chặn: báo như kiểm ở trên.
   */
  private write<T>(
    actor: StaffUser,
    work: (tx: pg.PoolClient, current: StaffUser) => Promise<T>,
  ): Promise<T> {
    return translatePeriodLocked(() =>
      this.db.transaction(async (tx) => {
        const current = await lockActor(tx, actor);
        if (!this.policy.recordPayments(current)) {
          throw new ForbiddenException('Không có quyền ghi giá và khoản thu');
        }
        return work(tx, current);
      }),
    );
  }

  private async lockBooking(
    tx: pg.PoolClient,
    bookingId: string,
    actor: StaffUser,
  ): Promise<LockedBooking> {
    const { rows } = await tx.query<LockedBooking>(
      `SELECT status, confirmed_at IS NOT NULL AS "wasConfirmed", ${PRICE_COLUMNS}
       FROM bookings
       WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
      [bookingId, actor.hotelId],
    );
    if (!rows[0]) throw bookingMissing();
    return rows[0];
  }

  private async findRequest(
    tx: pg.PoolClient,
    actor: StaffUser,
    requestId: string,
  ): Promise<(PaymentRow & { bookingId: string }) | undefined> {
    const { rows } = await tx.query<PaymentRow & { bookingId: string }>(
      `SELECT ${PAYMENT_COLUMNS}, booking_id AS "bookingId" FROM payments
       WHERE hotel_id = $1 AND request_id = $2`,
      [actor.hotelId, requestId],
    );
    return rows[0];
  }

  private async insert(
    tx: pg.PoolClient,
    actor: StaffUser,
    bookingId: string,
    p: Omit<PaymentRow, 'id' | 'createdAt'>,
  ): Promise<PaymentRow> {
    // Cùng booking thì khoá booking đã xếp hàng các lần gửi lại. Hai booking khác nhau dùng
    // chung một mã cùng lúc thì ràng buộc UNIQUE chặn: báo như mã đã dùng.
    const { rows } = await tx
      .query<PaymentRow>(
        `INSERT INTO payments
         (hotel_id, booking_id, kind, method, amount_vnd, corrects_id, request_id)
       VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING ${PAYMENT_COLUMNS}`,
        [
          actor.hotelId,
          bookingId,
          p.kind,
          p.method,
          p.amountVnd,
          p.correctsId,
          p.requestId,
        ],
      )
      .catch((error: unknown) => {
        if (error instanceof pg.DatabaseError && error.code === '23505') {
          throw requestReused();
        }
        throw error;
      });
    return rows[0];
  }
}

type PriceInput = Omit<BookingPrice, 'guestTotalVnd'>;

const samePrice = (a: PriceInput, b: PriceInput): boolean =>
  a.listPriceVnd === b.listPriceVnd &&
  a.hotelDiscountVnd === b.hotelDiscountVnd &&
  a.channelDiscountVnd === b.channelDiscountVnd;

const priceOf = ({
  status: _status,
  wasConfirmed: _wasConfirmed,
  ...price
}: LockedBooking): BookingPrice => price;

const strip = ({
  bookingId: _bookingId,
  ...row
}: PaymentRow & { bookingId: string }): PaymentRow => row;
