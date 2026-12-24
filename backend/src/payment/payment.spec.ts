import {
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import pg from 'pg';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { PaymentReviewService } from './payment-review.service.js';
import {
  correctPaymentSchema,
  MAX_VND,
  recordPaymentSchema,
  setPriceSchema,
  type PaymentRow,
  type SetPrice,
} from './payment.js';
import { PaymentService } from './payment.service.js';

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) => Promise.resolve(user));
});

const HOTEL = 'h1';
const BOOKING = 'b1';
const REQ = '11111111-1111-4111-8111-111111111111';
const REQ2 = '22222222-2222-4222-8222-222222222222';

const actor: StaffUser = {
  id: 's1',
  hotelId: HOTEL,
  code: 'LT1',
  displayName: 'Le tan',
  role: 'receptionist',
  permissions: [],
  mustChangePassword: false,
  sessionId: 'sess',
};

const bookingRow = (status = 'confirmed', wasConfirmed = true) => ({
  status,
  wasConfirmed,
  listPriceVnd: 300_000,
  hotelDiscountVnd: null,
  channelDiscountVnd: null,
  guestTotalVnd: 300_000,
});

const dbError = (fields: { code?: string; constraint?: string }) => {
  const error = new pg.DatabaseError('db error', 0, 'error');
  Object.assign(error, fields);
  return error;
};

type Existing = PaymentRow & { bookingId: string };

/**
 * Giả transaction: trả kết quả theo câu SQL. `insert` nhận tham số INSERT và trả dòng
 * database sẽ trả (hoặc ném lỗi).
 */
function fakeTx(opts: {
  booking?: ReturnType<typeof bookingRow> | null;
  existing?: Existing;
  original?: { kind: PaymentRow['kind']; amountVnd: number };
  insert?: (params: unknown[]) => PaymentRow;
  checkedIn?: boolean;
}) {
  const query = vi.fn(async (sql: string, params: unknown[] = []) => {
    if (sql.includes('FROM bookings') && sql.includes('FOR NO KEY UPDATE')) {
      return {
        rows: opts.booking === null ? [] : [opts.booking ?? bookingRow()],
      };
    }
    if (sql.includes('request_id = $2')) {
      return { rows: opts.existing ? [opts.existing] : [] };
    }
    if (sql.includes('SELECT kind, amount_vnd')) {
      return { rows: opts.original ? [opts.original] : [] };
    }
    if (sql.includes('INSERT INTO payments')) {
      if (!opts.insert) throw new Error('INSERT không mong đợi');
      return { rows: [opts.insert(params)] };
    }
    if (sql.includes('FROM booking_rooms')) {
      return { rows: [{ checkedIn: opts.checkedIn ?? false }] };
    }
    if (sql.includes('INSERT INTO payment_reviews')) return { rows: [] };
    // Đơn chưa vào kỳ đối soát nào.
    if (sql.includes('FROM booking_settlement')) return { rows: [] };
    throw new Error(`SQL không mong đợi: ${sql}`);
  });
  return { query } as unknown as pg.PoolClient & {
    query: typeof query;
  };
}

/** Dòng database trả về sau INSERT, dựng từ tham số INSERT. */
const echoInsert =
  (id = 'p-new') =>
  (params: unknown[]): PaymentRow => ({
    id,
    kind: params[2] as PaymentRow['kind'],
    method: params[3] as PaymentRow['method'],
    amountVnd: params[4] as number,
    correctsId: params[5] as string | null,
    requestId: params[6] as string,
    createdAt: new Date('2026-12-19T00:00:00Z'),
  });

function setup(tx: ReturnType<typeof fakeTx>) {
  const db = {
    transaction: vi.fn((work: (t: pg.PoolClient) => Promise<unknown>) =>
      work(tx),
    ),
    query: vi.fn(),
  } as unknown as DatabaseService;
  const audit = { record: vi.fn() } as unknown as AuditService & {
    record: ReturnType<typeof vi.fn>;
  };
  // Dùng service duyệt thật: onRecorded/onCorrected chỉ chạm tx truyền vào.
  const reviews = new PaymentReviewService(db, audit);
  const onRecorded = vi.spyOn(reviews, 'onRecorded');
  const onCorrected = vi.spyOn(reviews, 'onCorrected').mockResolvedValue();
  const service = new PaymentService(db, audit, reviews);
  return { service, audit, onRecorded, onCorrected };
}

const sqlCalls = (tx: ReturnType<typeof fakeTx>, needle: string) =>
  tx.query.mock.calls.filter(([sql]) => String(sql).includes(needle));

describe('payment schemas', () => {
  it('khoản thu: số nguyên dương, không quá MAX_VND, requestId là uuid', () => {
    const ok = {
      requestId: REQ,
      kind: 'booking',
      method: 'cash',
      amountVnd: 1,
    };
    expect(recordPaymentSchema.safeParse(ok).success).toBe(true);
    for (const amountVnd of [0, -5, 1.5, 1_000_000_001]) {
      expect(recordPaymentSchema.safeParse({ ...ok, amountVnd }).success).toBe(
        false,
      );
    }
    expect(
      recordPaymentSchema.safeParse({ ...ok, requestId: 'abc' }).success,
    ).toBe(false);
    expect(recordPaymentSchema.safeParse({ ...ok, extra: 1 }).success).toBe(
      false,
    );
  });

  it('sửa bớt: nhận số dương (lưu âm ở service), không nhận số âm', () => {
    const base = { requestId: REQ, correctsId: REQ2, method: 'cash' };
    expect(
      correctPaymentSchema.safeParse({ ...base, amountVnd: 100 }).success,
    ).toBe(true);
    expect(
      correctPaymentSchema.safeParse({ ...base, amountVnd: -100 }).success,
    ).toBe(false);
  });

  it('giá: tổng giảm không vượt giá thật; null là chưa biết', () => {
    expect(
      setPriceSchema.safeParse({
        listPriceVnd: 100,
        hotelDiscountVnd: 60,
        channelDiscountVnd: 50,
      }).success,
    ).toBe(false);
    expect(
      setPriceSchema.safeParse({
        listPriceVnd: null,
        hotelDiscountVnd: 60,
        channelDiscountVnd: 50,
      }).success,
    ).toBe(true);
    expect(
      setPriceSchema.safeParse({
        listPriceVnd: 100,
        hotelDiscountVnd: 60,
        channelDiscountVnd: null,
      }).success,
    ).toBe(true);
  });
});

describe('payment schemas: biên và trường thừa', () => {
  const ok = (r: { success: boolean }) => expect(r.success).toBe(true);
  const bad = (r: { success: boolean }) => expect(r.success).toBe(false);
  const notNumbers = [
    '100',
    NaN,
    Infinity,
    -Infinity,
    null,
    undefined,
    true,
    {},
  ] as unknown[];

  it('MAX_VND là 1 tỷ', () => {
    expect(MAX_VND).toBe(1_000_000_000);
  });

  describe('recordPaymentSchema', () => {
    const base = {
      requestId: REQ,
      kind: 'booking',
      method: 'cash',
      amountVnd: 100_000,
    };

    it('nhận đúng biên 1 và MAX_VND, mọi kind/method hợp lệ', () => {
      ok(recordPaymentSchema.safeParse({ ...base, amountVnd: 1 }));
      ok(recordPaymentSchema.safeParse({ ...base, amountVnd: MAX_VND }));
      for (const kind of ['booking', 'extra']) {
        for (const method of ['banking', 'cash']) {
          ok(recordPaymentSchema.safeParse({ ...base, kind, method }));
        }
      }
    });

    it.each([0, -0, -1, 0.5, 99_999.9, MAX_VND + 1, Number.MAX_SAFE_INTEGER])(
      'từ chối amountVnd = %s',
      (amountVnd) => {
        bad(recordPaymentSchema.safeParse({ ...base, amountVnd }));
      },
    );

    it('từ chối amountVnd không phải số (không ép kiểu chuỗi)', () => {
      for (const amountVnd of notNumbers) {
        bad(recordPaymentSchema.safeParse({ ...base, amountVnd }));
      }
    });

    it('từ chối kind/method lạ, thiếu trường, trường thừa', () => {
      bad(recordPaymentSchema.safeParse({ ...base, kind: 'refund' }));
      bad(recordPaymentSchema.safeParse({ ...base, method: 'card' }));
      bad(recordPaymentSchema.safeParse({ ...base, method: 'CASH' }));
      for (const key of Object.keys(base)) {
        const { [key as keyof typeof base]: _drop, ...rest } = base;
        bad(recordPaymentSchema.safeParse(rest));
      }
      bad(recordPaymentSchema.safeParse({ ...base, correctsId: REQ2 }));
      bad(recordPaymentSchema.safeParse({ ...base, hotelId: REQ2 }));
    });
  });

  describe('correctPaymentSchema', () => {
    const base = {
      requestId: REQ,
      correctsId: REQ2,
      method: 'banking',
      amountVnd: 50_000,
    };

    it('nhận đúng biên 1 và MAX_VND', () => {
      ok(correctPaymentSchema.safeParse({ ...base, amountVnd: 1 }));
      ok(correctPaymentSchema.safeParse({ ...base, amountVnd: MAX_VND }));
    });

    it.each([0, -1, -50_000, 1.5, MAX_VND + 1])(
      'từ chối amountVnd = %s',
      (amountVnd) => {
        bad(correctPaymentSchema.safeParse({ ...base, amountVnd }));
      },
    );

    it('từ chối amountVnd không phải số', () => {
      for (const amountVnd of notNumbers) {
        bad(correctPaymentSchema.safeParse({ ...base, amountVnd }));
      }
    });

    it('correctsId phải là uuid, được đổi về chữ thường', () => {
      bad(correctPaymentSchema.safeParse({ ...base, correctsId: 'p-orig' }));
      bad(correctPaymentSchema.safeParse({ ...base, requestId: 'abc' }));
      const parsed = correctPaymentSchema.safeParse({
        ...base,
        correctsId: '2A2A2A2A-2222-4222-8222-222222222222',
      });
      expect(parsed.success).toBe(true);
      expect(parsed.data?.correctsId).toBe(
        '2a2a2a2a-2222-4222-8222-222222222222',
      );
    });

    it('từ chối trường thừa (kind lấy từ khoản gốc, không cho gửi)', () => {
      bad(correctPaymentSchema.safeParse({ ...base, kind: 'booking' }));
      bad(correctPaymentSchema.safeParse({ ...base, extra: 1 }));
      bad(correctPaymentSchema.safeParse({ ...base, method: 'card' }));
    });
  });

  describe('setPriceSchema', () => {
    const base = {
      listPriceVnd: 300_000,
      hotelDiscountVnd: 50_000,
      channelDiscountVnd: 20_000,
    };

    it('nhận 0, MAX_VND, toàn null', () => {
      ok(
        setPriceSchema.safeParse({
          listPriceVnd: 0,
          hotelDiscountVnd: 0,
          channelDiscountVnd: 0,
        }),
      );
      ok(
        setPriceSchema.safeParse({
          listPriceVnd: MAX_VND,
          hotelDiscountVnd: null,
          channelDiscountVnd: null,
        }),
      );
      ok(
        setPriceSchema.safeParse({
          listPriceVnd: null,
          hotelDiscountVnd: null,
          channelDiscountVnd: null,
        }),
      );
    });

    it('tổng giảm bằng đúng giá thật thì nhận, hơn 1 đồng thì từ chối', () => {
      ok(
        setPriceSchema.safeParse({
          listPriceVnd: 100,
          hotelDiscountVnd: 60,
          channelDiscountVnd: 40,
        }),
      );
      bad(
        setPriceSchema.safeParse({
          listPriceVnd: 100,
          hotelDiscountVnd: 60,
          channelDiscountVnd: 41,
        }),
      );
      bad(
        setPriceSchema.safeParse({
          listPriceVnd: 100,
          hotelDiscountVnd: null,
          channelDiscountVnd: 101,
        }),
      );
      bad(
        setPriceSchema.safeParse({
          listPriceVnd: 0,
          hotelDiscountVnd: 1,
          channelDiscountVnd: null,
        }),
      );
    });

    it.each(['listPriceVnd', 'hotelDiscountVnd', 'channelDiscountVnd'])(
      '%s: từ chối âm, lẻ, vượt MAX_VND, không phải số',
      (key) => {
        for (const v of [-1, 0.5, MAX_VND + 1, '100', NaN, Infinity]) {
          bad(setPriceSchema.safeParse({ ...base, [key]: v }));
        }
      },
    );

    it('phải gửi đủ ba trường (undefined không thay cho null)', () => {
      for (const key of Object.keys(base)) {
        const { [key as keyof typeof base]: _drop, ...rest } = base;
        bad(setPriceSchema.safeParse(rest));
      }
    });

    it('từ chối trường thừa (kể cả guestTotalVnd)', () => {
      bad(setPriceSchema.safeParse({ ...base, guestTotalVnd: 230_000 }));
      bad(setPriceSchema.safeParse({ ...base, extra: 1 }));
    });
  });
});

describe('PaymentService.record', () => {
  const input = {
    requestId: REQ,
    kind: 'booking' as const,
    method: 'cash' as const,
    amountVnd: 200_000,
  };

  it('ghi khoản tiền mặt, lọc theo khách sạn, ghi nhật ký, không vào hàng duyệt', async () => {
    const tx = fakeTx({ insert: echoInsert() });
    const { service, audit } = setup(tx);

    const row = await service.record(actor, BOOKING, input);

    expect(row).toMatchObject({ amountVnd: 200_000, correctsId: null });
    const [[, params]] = sqlCalls(tx, 'INSERT INTO payments');
    expect(params).toEqual([
      HOTEL,
      BOOKING,
      'booking',
      'cash',
      200_000,
      null,
      REQ,
    ]);
    expect(sqlCalls(tx, 'INSERT INTO payment_reviews')).toHaveLength(0);
    expect(audit.record).toHaveBeenCalledTimes(1);
    const entry = audit.record.mock.calls[0][1];
    expect(entry.action).toBe('payment.recorded');
    expect(entry.details).not.toHaveProperty('reviewStatus');
  });

  it('sau khoá nhân viên, khoá booking trước mọi truy vấn khác', async () => {
    const tx = fakeTx({ insert: echoInsert() });
    const { service } = setup(tx);
    await service.record(actor, BOOKING, input);
    expect(String(tx.query.mock.calls[0][0])).toContain('FOR NO KEY UPDATE');
    expect(tx.query.mock.calls[0][1]).toEqual([BOOKING, HOTEL]);
  });

  it('khoản banking vào hàng chờ duyệt trong cùng transaction', async () => {
    const tx = fakeTx({ insert: echoInsert('p-bank'), checkedIn: false });
    const { service, audit, onRecorded } = setup(tx);

    await service.record(actor, BOOKING, { ...input, method: 'banking' });

    const expected = 'pending';
    expect(onRecorded).toHaveBeenCalledWith(
      tx,
      HOTEL,
      BOOKING,
      expect.objectContaining({ id: 'p-bank' }),
    );
    const reviewInserts = sqlCalls(tx, 'INSERT INTO payment_reviews');
    expect(reviewInserts).toHaveLength(1);
    expect(reviewInserts[0][1]).toEqual(['p-bank', HOTEL, BOOKING, expected]);
    expect(audit.record.mock.calls[0][1].details.reviewStatus).toBe(expected);
  });

  it('banking khi khách đã check-in: ghi reconciled_direct', async () => {
    const tx = fakeTx({ insert: echoInsert('p-bank'), checkedIn: true });
    const { service } = setup(tx);
    await service.record(actor, BOOKING, { ...input, method: 'banking' });
    const reviewInserts = sqlCalls(tx, 'INSERT INTO payment_reviews');
    expect(reviewInserts).toHaveLength(1);
    expect(reviewInserts[0][1]).toEqual([
      'p-bank',
      HOTEL,
      BOOKING,
      'reconciled_direct',
    ]);
  });

  it('booking không tồn tại hoặc khác khách sạn: 404', async () => {
    const tx = fakeTx({ booking: null });
    const { service } = setup(tx);
    await expect(service.record(actor, BOOKING, input)).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });

  it.each(['held', 'expired'])(
    'booking trạng thái %s: booking_not_payable',
    async (status) => {
      const tx = fakeTx({ booking: bookingRow(status) });
      const { service } = setup(tx);
      await expect(service.record(actor, BOOKING, input)).rejects.toMatchObject(
        { response: { errorCode: 'booking_not_payable' } },
      );
      expect(sqlCalls(tx, 'INSERT INTO payments')).toHaveLength(0);
    },
  );

  it('chỗ giữ bị bỏ (huỷ, chưa từng xác nhận): không ghi tiền, không ghi giá', async () => {
    const tx = fakeTx({ booking: bookingRow('cancelled', false) });
    const { service } = setup(tx);
    const owner = { ...actor, role: 'owner' as const };
    await expect(service.record(owner, BOOKING, input)).rejects.toMatchObject({
      response: { errorCode: 'booking_not_payable' },
    });
    await expect(
      service.setPrice(owner, BOOKING, {
        listPriceVnd: 1,
        hotelDiscountVnd: null,
        channelDiscountVnd: null,
      }),
    ).rejects.toMatchObject({
      response: { errorCode: 'booking_not_payable' },
    });
    expect(sqlCalls(tx, 'INSERT INTO payments')).toHaveLength(0);
    expect(sqlCalls(tx, 'UPDATE bookings')).toHaveLength(0);
  });

  it('booking đã huỷ vẫn ghi được tiền', async () => {
    const tx = fakeTx({
      booking: bookingRow('cancelled'),
      insert: echoInsert(),
    });
    const { service } = setup(tx);
    await expect(service.record(actor, BOOKING, input)).resolves.toMatchObject({
      amountVnd: 200_000,
    });
  });

  it('gửi lại cùng requestId cùng nội dung: trả khoản cũ, không ghi thêm', async () => {
    const existing: Existing = {
      id: 'p-old',
      bookingId: BOOKING,
      kind: 'booking',
      method: 'cash',
      amountVnd: 200_000,
      correctsId: null,
      requestId: REQ,
      createdAt: new Date(),
    };
    const tx = fakeTx({ existing });
    const { service, audit } = setup(tx);

    const row = await service.record(actor, BOOKING, input);

    expect(row.id).toBe('p-old');
    expect(row).not.toHaveProperty('bookingId');
    expect(sqlCalls(tx, 'INSERT INTO payments')).toHaveLength(0);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it.each([
    ['booking khác', { bookingId: 'b2' }],
    ['số tiền khác', { amountVnd: 100_000 }],
    ['hình thức khác', { method: 'banking' as const }],
    ['loại khác', { kind: 'extra' as const }],
    ['là dòng sửa bớt', { correctsId: 'p0' }],
  ])('requestId đã dùng (%s): request_id_reused', async (_label, diff) => {
    const existing: Existing = {
      id: 'p-old',
      bookingId: BOOKING,
      kind: 'booking',
      method: 'cash',
      amountVnd: 200_000,
      correctsId: null,
      requestId: REQ,
      createdAt: new Date(),
      ...diff,
    };
    const tx = fakeTx({ existing });
    const { service } = setup(tx);
    await expect(service.record(actor, BOOKING, input)).rejects.toMatchObject({
      response: { errorCode: 'request_id_reused' },
    });
  });

  it('UNIQUE request_id đụng nhau lúc INSERT (23505): request_id_reused', async () => {
    const tx = fakeTx({
      insert: () => {
        throw dbError({ code: '23505' });
      },
    });
    const { service } = setup(tx);
    const promise = service.record(actor, BOOKING, input);
    await expect(promise).rejects.toBeInstanceOf(ConflictException);
    await expect(promise).rejects.toMatchObject({
      response: { errorCode: 'request_id_reused' },
    });
  });

  it('lỗi database khác thì ném nguyên', async () => {
    const error = dbError({ code: '40001' });
    const tx = fakeTx({
      insert: () => {
        throw error;
      },
    });
    const { service } = setup(tx);
    await expect(service.record(actor, BOOKING, input)).rejects.toBe(error);
  });
});

describe('PaymentService.correct', () => {
  const input = {
    requestId: REQ2,
    correctsId: 'p-orig',
    method: 'cash' as const,
    amountVnd: 50_000,
  };

  it('ghi dòng âm trỏ về khoản gốc, giữ loại của khoản gốc', async () => {
    const tx = fakeTx({
      original: { kind: 'extra', amountVnd: 200_000 },
      insert: echoInsert('p-fix'),
    });
    const { service, audit, onCorrected } = setup(tx);

    const row = await service.correct(actor, BOOKING, input);

    expect(row).toMatchObject({
      amountVnd: -50_000,
      correctsId: 'p-orig',
      kind: 'extra',
    });
    const [[, params]] = sqlCalls(tx, 'INSERT INTO payments');
    expect(params).toEqual([
      HOTEL,
      BOOKING,
      'extra',
      'cash',
      -50_000,
      'p-orig',
      REQ2,
    ]);
    // Khoản gốc phải lọc theo cả booking và khách sạn.
    const [[, origParams]] = sqlCalls(tx, 'SELECT kind, amount_vnd');
    expect(origParams).toEqual(['p-orig', BOOKING, HOTEL]);
    expect(audit.record.mock.calls[0][1].action).toBe('payment.corrected');
    expect(onCorrected).toHaveBeenCalledWith(tx, actor, BOOKING, row);
  });

  it('database chặn hoàn quá số đã thu: over_corrected', async () => {
    const cause = dbError({
      code: '23514',
      constraint: 'payments_over_corrected',
    });
    const tx = fakeTx({
      original: { kind: 'booking', amountVnd: 200_000 },
      insert: () => {
        throw cause;
      },
    });
    const { service, audit, onCorrected } = setup(tx);

    const promise = service.correct(actor, BOOKING, {
      ...input,
      amountVnd: 300_000,
    });
    await expect(promise).rejects.toBeInstanceOf(ConflictException);
    await expect(promise).rejects.toMatchObject({
      response: { errorCode: 'over_corrected' },
      cause,
    });
    expect(audit.record).not.toHaveBeenCalled();
    expect(onCorrected).not.toHaveBeenCalled();
  });

  it('khoản gốc không có (hoặc thuộc booking/khách sạn khác): 404', async () => {
    const tx = fakeTx({});
    const { service } = setup(tx);
    await expect(service.correct(actor, BOOKING, input)).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });

  it('không sửa dòng điều chỉnh (khoản âm)', async () => {
    const tx = fakeTx({ original: { kind: 'booking', amountVnd: -10_000 } });
    const { service } = setup(tx);
    await expect(service.correct(actor, BOOKING, input)).rejects.toMatchObject({
      status: 400,
    });
    expect(sqlCalls(tx, 'INSERT INTO payments')).toHaveLength(0);
  });

  it('gửi lại cùng requestId cùng nội dung: trả dòng cũ', async () => {
    const existing: Existing = {
      id: 'p-fix',
      bookingId: BOOKING,
      kind: 'booking',
      method: 'cash',
      amountVnd: -50_000,
      correctsId: 'p-orig',
      requestId: REQ2,
      createdAt: new Date(),
    };
    const tx = fakeTx({ existing });
    const { service, audit } = setup(tx);
    await expect(service.correct(actor, BOOKING, input)).resolves.toMatchObject(
      {
        id: 'p-fix',
      },
    );
    expect(sqlCalls(tx, 'INSERT INTO payments')).toHaveLength(0);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it.each([
    ['trỏ khoản gốc khác', { correctsId: 'p-other' }],
    ['số tiền khác', { amountVnd: -40_000 }],
    ['không trỏ khoản gốc', { correctsId: null }],
    ['là khoản thu gốc', { correctsId: null, amountVnd: 50_000 }],
    ['hình thức khác', { method: 'banking' as const }],
  ])('requestId đã dùng (%s): request_id_reused', async (_label, diff) => {
    const existing: Existing = {
      id: 'p-fix',
      bookingId: BOOKING,
      kind: 'booking',
      method: 'cash',
      amountVnd: -50_000,
      correctsId: 'p-orig',
      requestId: REQ2,
      createdAt: new Date(),
      ...diff,
    };
    const tx = fakeTx({ existing });
    const { service } = setup(tx);
    await expect(service.correct(actor, BOOKING, input)).rejects.toMatchObject({
      response: { errorCode: 'request_id_reused' },
    });
  });
});

describe('PaymentService.list', () => {
  it('cộng khoản thu theo loại, đã trừ dòng sửa âm', async () => {
    const pay = (
      id: string,
      kind: PaymentRow['kind'],
      amountVnd: number,
      correctsId: string | null = null,
    ): PaymentRow => ({
      id,
      kind,
      method: 'cash',
      amountVnd,
      correctsId,
      requestId: id,
      createdAt: new Date(),
    });
    const price = {
      listPriceVnd: 300_000,
      hotelDiscountVnd: null,
      channelDiscountVnd: null,
      guestTotalVnd: 300_000,
    };
    const payments = [
      pay('a', 'booking', 200_000),
      pay('b', 'booking', 100_000),
      pay('c', 'booking', -30_000, 'a'),
      pay('d', 'extra', 50_000),
      pay('e', 'extra', -50_000, 'd'),
    ];
    const query = vi
      .fn()
      .mockResolvedValueOnce([price])
      .mockResolvedValueOnce(payments);
    const db = { query } as unknown as DatabaseService;
    const service = new PaymentService(
      db,
      {} as AuditService,
      {} as PaymentReviewService,
    );

    const result = await service.list(actor, BOOKING);

    expect(result.collected).toEqual({ bookingVnd: 270_000, extraVnd: 0 });
    expect(result.payments).toHaveLength(5);
    expect(query.mock.calls[0][1]).toEqual([BOOKING, HOTEL]);
    expect(query.mock.calls[1][1]).toEqual([BOOKING, HOTEL]);
  });

  it('booking không có: 404', async () => {
    const db = {
      query: vi.fn().mockResolvedValue([]),
    } as unknown as DatabaseService;
    const service = new PaymentService(
      db,
      {} as AuditService,
      {} as PaymentReviewService,
    );
    await expect(service.list(actor, BOOKING)).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });
});

describe('PaymentService.setPrice', () => {
  const price: SetPrice = {
    listPriceVnd: 400_000,
    hotelDiscountVnd: 50_000,
    channelDiscountVnd: null,
  };

  function priceTx(opts: {
    status?: string;
    paid?: boolean;
    after?: SetPrice;
  }) {
    const query = vi.fn(async (sql: string) => {
      if (sql.includes('FOR NO KEY UPDATE')) {
        return { rows: [bookingRow(opts.status)] };
      }
      if (sql.includes('SELECT 1 FROM payments')) {
        return { rows: opts.paid ? [{}] : [] };
      }
      if (sql.includes('UPDATE bookings')) {
        const after = opts.after ?? price;
        return { rows: [{ ...after, guestTotalVnd: null }] };
      }
      // Đơn chưa vào kỳ đối soát nào.
      if (sql.includes('FROM booking_settlement')) return { rows: [] };
      throw new Error(`SQL không mong đợi: ${sql}`);
    });
    return { query } as unknown as ReturnType<typeof fakeTx>;
  }

  it('lễ tân sửa giá khi chưa có khoản thu: ghi nhật ký', async () => {
    const tx = priceTx({});
    const { service, audit } = setup(tx);
    await service.setPrice(actor, BOOKING, price);
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record.mock.calls[0][1].action).toBe('booking.price_updated');
  });

  it('không đổi gì: không ghi nhật ký', async () => {
    const tx = priceTx({
      after: {
        listPriceVnd: 300_000,
        hotelDiscountVnd: null,
        channelDiscountVnd: null,
      },
    });
    const { service, audit } = setup(tx);
    await service.setPrice(actor, BOOKING, {
      listPriceVnd: 300_000,
      hotelDiscountVnd: null,
      channelDiscountVnd: null,
    });
    expect(audit.record).not.toHaveBeenCalled();
  });

  it.each([
    ['đã có khoản thu', { paid: true }],
    ['booking đã huỷ', { status: 'cancelled' }],
  ])('lễ tân, %s: price_locked', async (_label, opts) => {
    const tx = priceTx(opts);
    const { service } = setup(tx);
    await expect(service.setPrice(actor, BOOKING, price)).rejects.toMatchObject(
      {
        response: { errorCode: 'price_locked' },
      },
    );
    expect(sqlCalls(tx, 'UPDATE bookings')).toHaveLength(0);
  });

  it('quản lý sửa được giá dù đã có khoản thu', async () => {
    const tx = priceTx({ paid: true });
    const { service } = setup(tx);
    await expect(
      service.setPrice({ ...actor, role: 'manager' }, BOOKING, price),
    ).resolves.toMatchObject({ listPriceVnd: 400_000 });
  });

  it('booking chưa xác nhận: booking_not_payable', async () => {
    const tx = priceTx({ status: 'held' });
    const { service } = setup(tx);
    await expect(service.setPrice(actor, BOOKING, price)).rejects.toMatchObject(
      {
        response: { errorCode: 'booking_not_payable' },
      },
    );
  });
});

beforeEach(() => {
  vi.restoreAllMocks();
});

describe('Quyền đổi trong lúc chờ khoá', () => {
  const price: SetPrice = {
    listPriceVnd: 400_000,
    hotelDiscountVnd: null,
    channelDiscountVnd: null,
  };
  const pay = {
    requestId: REQ,
    kind: 'booking' as const,
    method: 'cash' as const,
    amountVnd: 1_000,
  };
  const calls: [string, (s: PaymentService) => Promise<unknown>][] = [
    ['sửa giá', (s) => s.setPrice(actor, BOOKING, price)],
    ['ghi thu', (s) => s.record(actor, BOOKING, pay)],
    [
      'sửa khoản',
      (s) =>
        s.correct(actor, BOOKING, {
          requestId: REQ,
          correctsId: 'p1',
          method: 'cash',
          amountVnd: 1_000,
        }),
    ],
  ];

  it.each(calls)('%s: vừa bị hạ xuống kế toán thì 403', async (_name, run) => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'accountant' });
    const tx = fakeTx({});
    const { service, audit } = setup(tx);
    await expect(run(service)).rejects.toBeInstanceOf(ForbiddenException);
    expect(lockActor).toHaveBeenCalledWith(tx, actor);
    expect(tx.query).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });

  it.each(calls)('%s: phiên vừa bị thu hồi thì 401', async (_name, run) => {
    vi.mocked(lockActor).mockRejectedValue(new UnauthorizedException());
    const tx = fakeTx({});
    const { service } = setup(tx);
    await expect(run(service)).rejects.toBeInstanceOf(UnauthorizedException);
    expect(tx.query).not.toHaveBeenCalled();
  });
});
