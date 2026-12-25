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
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type {
  CashExpense,
  CloseShift,
  ClosedShift,
  ClosedShiftDetail,
  CurrentShift,
  RecordExpense,
  ShiftPayment,
  ShiftPaymentsQuery,
  ShiftsQuery,
} from './cash-shift.js';

const requestReused = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Mã yêu cầu đã dùng cho một lệnh khác',
    errorCode: 'request_id_reused',
  });
const shiftChanged = () =>
  new ConflictException({
    statusCode: 409,
    message:
      'Tiền trong két vừa đổi (có khoản mới, hoặc người khác vừa kết ca). Xem lại rồi kết ca',
    errorCode: 'cash_shift_changed',
  });
const shiftClosed = (cause?: unknown) =>
  new ConflictException(
    {
      statusCode: 409,
      message: 'Ca này đã kết, không sửa được nữa',
      errorCode: 'cash_shift_closed',
    },
    cause === undefined ? undefined : { cause },
  );

/**
 * Hai số nguyên dùng cho khoá tư vấn kết ca (dạng hai khoá, không đụng khoá một số của đối
 * soát): kết ca của một khách sạn chạy lần lượt.
 */
const CLOSE_LOCK_SPACE = 1798060;
/** Khoá tư vấn theo mã yêu cầu khoản chi: hai lần gửi cùng mã chạy lần lượt. */
const EXPENSE_LOCK_SPACE = 1798061;

const SNAPSHOT = 'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY';

// bigint về JS là chuỗi; tiền ở đây cỡ tỷ nên float8 vẫn đúng tuyệt đối.
const staffRef = (alias: string) =>
  `CASE WHEN ${alias}.id IS NULL THEN NULL
     ELSE json_build_object('code', ${alias}.code, 'displayName', ${alias}.display_name) END`;
const EXPENSE_SELECT = `
  SELECT e.id, e.amount_vnd::float8 AS "amountVnd", e.reason, e.created_at AS "createdAt",
    ${staffRef('c')} AS "createdBy", e.voided_at AS "voidedAt", ${staffRef('v')} AS "voidedBy"
  FROM cash_expenses e
  JOIN staff c ON c.id = e.created_by
  LEFT JOIN staff v ON v.id = e.voided_by`;
const SHIFT_SELECT = `
  SELECT s.id, s.seq::float8 AS seq, s.opened_at AS "openedAt", s.closed_at AS "closedAt",
    ${staffRef('k')} AS "closedBy",
    s.opening_cash_vnd::float8 AS "openingCashVnd", s.cash_in_vnd::float8 AS "cashInVnd",
    s.cash_out_vnd::float8 AS "cashOutVnd", s.expenses_vnd::float8 AS "expensesVnd",
    s.expected_cash_vnd::float8 AS "expectedCashVnd",
    s.counted_cash_vnd::float8 AS "countedCashVnd",
    s.difference_vnd::float8 AS "differenceVnd", s.close_note AS note,
    (SELECT count(*) FROM cash_expenses e
      WHERE e.shift_id = s.id AND e.voided_at IS NULL)::int AS "expenseCount"
  FROM cash_shifts s JOIN staff k ON k.id = s.closed_by`;

/**
 * Kết ca tiền mặt (câu 102: A; docs/nghiep-vu-khach-san.md mục 3 "Kết ca"). Mỗi khách sạn một
 * két đang mở; database gán két cho mỗi khoản tiền mặt và khoản chi (trigger, migration
 * `1798060000000`), cộng số lúc kết và chặn sửa, xoá phiếu đã kết. Code chỉ kiểm quyền, kiểm
 * số người dùng đang thấy và ghi nhật ký.
 *
 * Thứ tự khoá: nhân viên (`lockActor`), khoá tư vấn kết ca của khách sạn, dòng két. Ghi tiền
 * giữ dòng két FOR SHARE (trigger) sau khoá booking; kết ca không khoá booking nên không vòng.
 * Lý do khoản chi và ghi chú kết ca không đưa vào nhật ký, log hay thông báo lỗi.
 */
@Injectable()
export class CashShiftService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Một snapshot cho cả màn: số cộng khớp danh sách khoản chi. */
  async current(actor: StaffUser): Promise<CurrentShift> {
    return this.db.transaction(async (tx) => {
      await tx.query(SNAPSHOT);
      return this.readCurrent(tx, actor.hotelId);
    });
  }

  recordExpense(actor: StaffUser, input: RecordExpense): Promise<CashExpense> {
    return this.write(actor, async (tx) => {
      // Hai lần gửi cùng mã cùng lúc: lần sau chờ lần trước xong rồi thấy khoản đã ghi, trả đúng
      // khoản đó (không báo 409 khiến quầy nhập lại). Không dùng ON CONFLICT: trigger gán két
      // chạy trước khi xét trùng, có thể mở một két rỗng thừa.
      await tx.query('SELECT pg_advisory_xact_lock($1, hashtext($2))', [
        EXPENSE_LOCK_SPACE,
        `${actor.hotelId}:${input.requestId}`,
      ]);
      const existing = await this.expenseByRequest(tx, actor, input.requestId);
      if (existing) {
        if (
          existing.amountVnd !== input.amountVnd ||
          existing.reason !== input.reason
        ) {
          throw requestReused();
        }
        return existing;
      }
      // Trigger gán két đang mở (mở két mới nếu chưa có). UNIQUE vẫn chặn nếu khoá trên bị
      // bỏ qua (ghi thẳng database).
      const { rows } = await tx
        .query<{ id: string; shiftId: string }>(
          `INSERT INTO cash_expenses (hotel_id, amount_vnd, reason, request_id, created_by)
           VALUES ($1, $2, $3, $4, $5) RETURNING id, shift_id AS "shiftId"`,
          [
            actor.hotelId,
            input.amountVnd,
            input.reason,
            input.requestId,
            actor.id,
          ],
        )
        .catch((error: unknown) => {
          if (error instanceof pg.DatabaseError && error.code === '23505') {
            throw requestReused();
          }
          throw error;
        });
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'cash_shift.expense_recorded',
        target: { type: 'cash_shift', id: rows[0].shiftId },
        details: { expenseId: rows[0].id, amountVnd: input.amountVnd },
      });
      return this.expense(tx, actor, rows[0].id);
    });
  }

  /** Huỷ khoản chi ghi nhầm khi két còn mở. Dòng gốc giữ nguyên, ghi ai huỷ, lúc nào. */
  voidExpense(actor: StaffUser, expenseId: string): Promise<CashExpense> {
    return this.write(actor, async (tx) => {
      const { rows } = await tx.query<{
        shiftId: string;
        voided: boolean;
        amountVnd: number;
      }>(
        `SELECT shift_id AS "shiftId", voided_at IS NOT NULL AS voided,
           amount_vnd::float8 AS "amountVnd"
         FROM cash_expenses WHERE id = $1 AND hotel_id = $2 FOR UPDATE`,
        [expenseId, actor.hotelId],
      );
      const row = rows[0];
      if (!row) throw new NotFoundException('Không tìm thấy khoản chi');
      if (row.voided) return this.expense(tx, actor, expenseId);
      try {
        await tx.query(
          `UPDATE cash_expenses SET voided_at = now(), voided_by = $3
           WHERE id = $1 AND hotel_id = $2`,
          [expenseId, actor.hotelId, actor.id],
        );
      } catch (error) {
        if (
          error instanceof pg.DatabaseError &&
          error.constraint === 'cash_shift_closed'
        ) {
          throw shiftClosed(error);
        }
        throw error;
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'cash_shift.expense_voided',
        target: { type: 'cash_shift', id: row.shiftId },
        details: { expenseId, amountVnd: row.amountVnd },
      });
      return this.expense(tx, actor, expenseId);
    });
  }

  close(actor: StaffUser, input: CloseShift): Promise<ClosedShift> {
    return this.write(actor, async (tx) => {
      await tx.query('SELECT pg_advisory_xact_lock($1, hashtext($2))', [
        CLOSE_LOCK_SPACE,
        actor.hotelId,
      ]);
      const { rows: done } = await tx.query<{
        id: string;
        openingCashVnd: number;
        countedCashVnd: number;
        note: string | null;
      }>(
        `SELECT id, opening_cash_vnd::float8 AS "openingCashVnd",
           counted_cash_vnd::float8 AS "countedCashVnd", close_note AS note
         FROM cash_shifts WHERE hotel_id = $1 AND close_request_id = $2`,
        [actor.hotelId, input.requestId],
      );
      if (done[0]) {
        // Gửi lại lệnh đã chốt (mất phản hồi): trả đúng phiếu cũ.
        const same =
          done[0].openingCashVnd === input.openingCashVnd &&
          done[0].countedCashVnd === input.countedCashVnd &&
          done[0].note === (input.note ?? null) &&
          (input.expected.shiftId === null ||
            input.expected.shiftId === done[0].id);
        if (!same) throw requestReused();
        return this.closedShift(tx, actor, done[0].id);
      }
      const open = await this.openShift(tx, actor.hotelId);
      if ((open ?? null) !== input.expected.shiftId) throw shiftChanged();
      // Cả ca không ghi gì: mở két rỗng rồi kết luôn, để vẫn có phiếu.
      const shiftId =
        open ??
        (
          await tx.query<{ id: string }>('SELECT cash_shift_open($1) AS id', [
            actor.hotelId,
          ])
        ).rows[0].id;
      // Chờ mọi lệnh ghi tiền, khoản chi đang giữ két này xong; lệnh tới sau chờ ta.
      await tx.query('SELECT 1 FROM cash_shifts WHERE id = $1 FOR UPDATE', [
        shiftId,
      ]);
      const sums = await this.sums(tx, shiftId);
      if (
        sums.cashInVnd !== input.expected.cashInVnd ||
        sums.cashOutVnd !== input.expected.cashOutVnd ||
        sums.expensesVnd !== input.expected.expensesVnd
      ) {
        throw shiftChanged();
      }
      // Trigger cộng lại số dưới khoá này và chặn sửa phiếu sau khi kết.
      await tx.query(
        `UPDATE cash_shifts SET closed_at = clock_timestamp(), closed_by = $3,
           close_request_id = $4, opening_cash_vnd = $5, counted_cash_vnd = $6,
           close_note = $7
         WHERE id = $1 AND hotel_id = $2`,
        [
          shiftId,
          actor.hotelId,
          actor.id,
          input.requestId,
          input.openingCashVnd,
          input.countedCashVnd,
          input.note ?? null,
        ],
      );
      const slip = await this.closedShift(tx, actor, shiftId);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'cash_shift.closed',
        target: { type: 'cash_shift', id: shiftId },
        details: {
          openingCashVnd: slip.openingCashVnd,
          cashInVnd: slip.cashInVnd,
          cashOutVnd: slip.cashOutVnd,
          expensesVnd: slip.expensesVnd,
          expectedCashVnd: slip.expectedCashVnd,
          countedCashVnd: slip.countedCashVnd,
          differenceVnd: slip.differenceVnd,
          expenseCount: slip.expenseCount,
        },
      });
      return slip;
    });
  }

  /** Phiếu đã kết, mới nhất trước. */
  list(actor: StaffUser, query: ShiftsQuery): Promise<ClosedShift[]> {
    return this.db.query<ClosedShift>(
      `${SHIFT_SELECT}
       WHERE s.hotel_id = $1 AND s.closed_at IS NOT NULL
         AND ($2::bigint IS NULL OR s.seq < $2)
       ORDER BY s.seq DESC LIMIT $3`,
      [actor.hotelId, query.before ?? null, query.limit],
    );
  }

  async detail(actor: StaffUser, shiftId: string): Promise<ClosedShiftDetail> {
    return this.db.transaction(async (tx) => {
      await tx.query(SNAPSHOT);
      const slip = await this.closedShift(tx, actor, shiftId);
      const { rows: expenses } = await tx.query<CashExpense>(
        `${EXPENSE_SELECT} WHERE e.shift_id = $1 AND e.hotel_id = $2
         ORDER BY e.created_at, e.id`,
        [shiftId, actor.hotelId],
      );
      return { ...slip, expenses };
    });
  }

  /**
   * Từng khoản tiền mặt của phiếu, cũ nhất trước: cộng lại đúng `cashInVnd`, `cashOutVnd`. Két
   * đã đóng không nhận thêm khoản nên các trang không lệch nhau.
   */
  payments(
    actor: StaffUser,
    shiftId: string,
    query: ShiftPaymentsQuery,
  ): Promise<ShiftPayment[]> {
    return this.db.transaction(async (tx) => {
      await tx.query(SNAPSHOT);
      await this.closedShift(tx, actor, shiftId);
      if (query.after) {
        const { rows } = await tx.query(
          `SELECT 1 FROM payments
           WHERE id = $1 AND cash_shift_id = $2 AND hotel_id = $3`,
          [query.after, shiftId, actor.hotelId],
        );
        if (!rows[0]) {
          throw new BadRequestException('Khoản đánh dấu trang không thuộc ca');
        }
      }
      // So mốc trong database: created_at có phần micro giây, qua JS sẽ mất.
      const { rows } = await tx.query<ShiftPayment>(
        `SELECT p.id, b.code AS "bookingCode", p.kind,
           p.amount_vnd::float8 AS "amountVnd", p.created_at AS "createdAt"
         FROM payments p
         JOIN bookings b ON b.id = p.booking_id AND b.hotel_id = p.hotel_id
         WHERE p.cash_shift_id = $1 AND p.hotel_id = $2
           AND ($3::uuid IS NULL OR (p.created_at, p.id) >
             (SELECT a.created_at, a.id FROM payments a WHERE a.id = $3))
         ORDER BY p.created_at, p.id LIMIT $4`,
        [shiftId, actor.hotelId, query.after ?? null, query.limit],
      );
      return rows;
    });
  }

  /** Đọc lại quyền dưới khoá nhân viên: người vừa bị khoá, hạ quyền không ghi nốt được. */
  private write<T>(
    actor: StaffUser,
    work: (tx: pg.PoolClient) => Promise<T>,
  ): Promise<T> {
    return this.db.transaction(async (tx) => {
      const current = await lockActor(tx, actor);
      if (!this.policy.closeCashShifts(current)) {
        throw new ForbiddenException('Không có quyền kết ca');
      }
      return work(tx);
    });
  }

  private async readCurrent(
    tx: pg.ClientBase,
    hotelId: string,
  ): Promise<CurrentShift> {
    const { rows } = await tx.query<{ id: string; openedAt: Date }>(
      `SELECT id, opened_at AS "openedAt" FROM cash_shifts
       WHERE hotel_id = $1 AND closed_at IS NULL`,
      [hotelId],
    );
    const { rows: previous } = await tx.query<{ closedAt: Date | null }>(
      `SELECT max(closed_at) AS "closedAt" FROM cash_shifts WHERE hotel_id = $1`,
      [hotelId],
    );
    const shift = rows[0] ?? null;
    const empty = { cashInVnd: 0, cashOutVnd: 0, expensesVnd: 0 };
    const sums = shift ? await this.sums(tx, shift.id) : empty;
    const { rows: expenses } = shift
      ? await tx.query<CashExpense>(
          `${EXPENSE_SELECT} WHERE e.shift_id = $1 AND e.hotel_id = $2
           ORDER BY e.created_at, e.id`,
          [shift.id, hotelId],
        )
      : { rows: [] };
    return {
      shift,
      previousClosedAt: previous[0]?.closedAt ?? null,
      ...sums,
      expenses,
    };
  }

  /** Cùng cách cộng với trigger `cash_shifts_guard`. */
  private async sums(tx: pg.ClientBase, shiftId: string) {
    const { rows } = await tx.query<{
      cashInVnd: number;
      cashOutVnd: number;
      expensesVnd: number;
    }>(
      `SELECT
         (SELECT COALESCE(sum(amount_vnd) FILTER (WHERE amount_vnd > 0), 0)
           FROM payments WHERE cash_shift_id = $1)::float8 AS "cashInVnd",
         (SELECT COALESCE(-sum(amount_vnd) FILTER (WHERE amount_vnd < 0), 0)
           FROM payments WHERE cash_shift_id = $1)::float8 AS "cashOutVnd",
         (SELECT COALESCE(sum(amount_vnd), 0) FROM cash_expenses
           WHERE shift_id = $1 AND voided_at IS NULL)::float8 AS "expensesVnd"`,
      [shiftId],
    );
    return rows[0];
  }

  private async openShift(
    tx: pg.ClientBase,
    hotelId: string,
  ): Promise<string | undefined> {
    const { rows } = await tx.query<{ id: string }>(
      'SELECT id FROM cash_shifts WHERE hotel_id = $1 AND closed_at IS NULL',
      [hotelId],
    );
    return rows[0]?.id;
  }

  private async closedShift(
    tx: pg.ClientBase,
    actor: StaffUser,
    shiftId: string,
  ): Promise<ClosedShift> {
    const { rows } = await tx.query<ClosedShift>(
      `${SHIFT_SELECT} WHERE s.id = $1 AND s.hotel_id = $2 AND s.closed_at IS NOT NULL`,
      [shiftId, actor.hotelId],
    );
    if (!rows[0]) throw new NotFoundException('Không tìm thấy phiếu kết ca');
    return rows[0];
  }

  private async expense(
    tx: pg.ClientBase,
    actor: StaffUser,
    expenseId: string,
  ): Promise<CashExpense> {
    const { rows } = await tx.query<CashExpense>(
      `${EXPENSE_SELECT} WHERE e.id = $1 AND e.hotel_id = $2`,
      [expenseId, actor.hotelId],
    );
    return rows[0];
  }

  private async expenseByRequest(
    tx: pg.ClientBase,
    actor: StaffUser,
    requestId: string,
  ): Promise<CashExpense | undefined> {
    const { rows } = await tx.query<CashExpense>(
      `${EXPENSE_SELECT} WHERE e.hotel_id = $1 AND e.request_id = $2`,
      [actor.hotelId, requestId],
    );
    return rows[0];
  }
}
