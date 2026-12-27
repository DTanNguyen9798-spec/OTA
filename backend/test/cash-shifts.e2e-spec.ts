// Kết ca tiền mặt (câu 102: A). Mỗi đồng tiền mặt thuộc đúng một két, kể cả khi ghi đúng lúc
// kết ca; phiếu đã kết, khoản chi không sửa, không xoá; gửi lại không tạo hai phiếu.
import { randomUUID } from 'node:crypto';
import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import { runner } from 'node-pg-migrate';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type {
  CashExpense,
  ClosedShift,
  ClosedShiftDetail,
  CurrentShift,
  ShiftPayment,
} from '../src/cash-shift/cash-shift.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const MIGRATION = '1798060000000';
const dir = join(import.meta.dirname, '..', 'db', 'migrations');
const sinceMigration = readdirSync(dir).filter(
  (f) => f.endsWith('.sql') && f.slice(0, MIGRATION.length) >= MIGRATION,
).length;
/** Cố định thứ tự id để test khoá biết dòng nào bị giữ. */
const IDS = {
  CHU: '00000000-0000-4000-8000-0000000000c1',
  QL: '00000000-0000-4000-8000-0000000000c2',
  LT: '00000000-0000-4000-8000-0000000000c3',
  LT2: '00000000-0000-4000-8000-0000000000c4',
  KT: '00000000-0000-4000-8000-0000000000c5',
  LTB: '00000000-0000-4000-8000-0000000000c6',
};
type Who = keyof typeof IDS;

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
let oldCashId: string;
const tokens = {} as Record<Who, string>;

const http = () => request(app.getHttpServer());
const auth = (who: Who) => ({ Authorization: `Bearer ${tokens[who]}` });
const current = async (who: Who = 'LT') =>
  (await http().get('/cash-shifts/current').set(auth(who)).expect(200))
    .body as CurrentShift;
const addExpense = (who: Who, body: object) =>
  http().post('/cash-shifts/current/expenses').set(auth(who)).send(body);
const voidExpense = (who: Who, id: string) =>
  http().post(`/cash-shifts/expenses/${id}/void`).set(auth(who)).send({});
const close = (who: Who, body: object) =>
  http().post('/cash-shifts/current/close').set(auth(who)).send(body);
/** Gửi ngay, không đợi tới lúc await. */
const closeNow = (who: Who, body: object) => close(who, body).then((r) => r);

/** Số đang thấy ở màn kết ca. */
const seen = (c: CurrentShift) => ({
  shiftId: c.shift?.id ?? null,
  cashInVnd: c.cashInVnd,
  cashOutVnd: c.cashOutVnd,
  expensesVnd: c.expensesVnd,
});
const closeBody = (c: CurrentShift, opening: number, counted: number) => ({
  requestId: randomUUID(),
  openingCashVnd: opening,
  countedCashVnd: counted,
  expected: seen(c),
});

async function booking(hotelId = hotelA) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, confirmed_at)
     VALUES ($1, 'walk_in', 'gau.truc', 'confirmed', now()) RETURNING id`,
    [hotelId],
  );
  return rows[0].id;
}

/** Ghi thẳng database (như mọi đường ghi tiền): trigger gán két. */
async function pay(
  bookingId: string,
  method: 'cash' | 'banking',
  amount: number,
  {
    corrects = null as string | null,
    hotelId = hotelA,
    db = pool as pg.ClientBase,
  } = {},
) {
  const { rows } = await db.query<{ id: string; shift: string | null }>(
    `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, corrects_id,
       request_id)
     VALUES ($1, $2, 'booking', $3, $4, $5, $6)
     RETURNING id, cash_shift_id AS shift`,
    [hotelId, bookingId, method, amount, corrects, randomUUID()],
  );
  return rows[0];
}

const waitBlocked = (count = 1) =>
  vi.waitFor(
    async () => {
      const { rows } = await pool.query(
        `SELECT 1 FROM pg_stat_activity
         WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0`,
      );
      expect(rows.length).toBeGreaterThanOrEqual(count);
    },
    { timeout: 3_000, interval: 20 },
  );

async function openShiftId(hotelId = hotelA) {
  const { rows } = await pool.query<{ id: string }>(
    'SELECT id FROM cash_shifts WHERE hotel_id = $1 AND closed_at IS NULL',
    [hotelId],
  );
  return rows[0]?.id ?? null;
}

/** Kết ca hiện tại cho sạch két trước mỗi test. */
async function closeAll() {
  const c = await current('CHU');
  if (c.shift) {
    await close('CHU', closeBody(c, 0, 0)).expect(201);
  }
}

const migrate = (direction: 'up' | 'down') =>
  runner({
    databaseUrl: database.url,
    dir,
    migrationsTable: 'pgmigrations',
    direction,
    count: sinceMigration,
    log: () => {},
  });

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);

  // Tiền mặt ghi trước khi có tính năng: chạy lùi migration, ghi, rồi chạy lại.
  await migrate('down');
  const old = await booking();
  oldCashId = (
    await pool.query<{ id: string }>(
      `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
       VALUES ($1, $2, 'booking', 'cash', 999000, $3) RETURNING id`,
      [hotelA, old, randomUUID()],
    )
  ).rows[0].id;
  await migrate('up');

  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();

  const staff: [Who, string, string, StaffRole][] = [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['LT2', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['LTB', hotelB, 'KSB', 'receptionist'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    await pool.query(
      `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash,
         must_change_password)
       VALUES ($1, $2, $3, $3, $4, $5, false)`,
      [IDS[code], hotelId, code, role, passwordHash],
    );
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('tiền ghi trước khi có kết ca', () => {
  it('không thuộc két nào, không dồn vào két đầu', async () => {
    const { rows } = await pool.query<{ shift: string | null }>(
      'SELECT cash_shift_id AS shift FROM payments WHERE id = $1',
      [oldCashId],
    );
    expect(rows[0].shift).toBeNull();
    const c = await current();
    expect(c).toMatchObject({
      shift: null,
      previousClosedAt: null,
      cashInVnd: 0,
      cashOutVnd: 0,
      expensesVnd: 0,
      expenses: [],
    });
    const id = await booking();
    await pay(id, 'cash', 100_000);
    const after = await current();
    expect(after.cashInVnd).toBe(100_000);
    const { body } = await close('LT', closeBody(after, 0, 100_000)).expect(
      201,
    );
    expect((body as ClosedShift).cashInVnd).toBe(100_000);
  });
});

describe('két và tiền đã ghi', () => {
  beforeEach(closeAll);

  it('tính tiền mặt thu, hoàn/sửa bớt bằng tiền mặt; bỏ chuyển khoản', async () => {
    const id = await booking();
    // Qua API ghi tiền thật, rồi thêm thẳng database.
    await http()
      .post(`/bookings/${id}/payments`)
      .set(auth('LT'))
      .send({
        requestId: randomUUID(),
        kind: 'booking',
        method: 'cash',
        amountVnd: 300_000,
      })
      .expect(201);
    const cash = await pay(id, 'cash', 200_000);
    const bank = await pay(id, 'banking', 500_000);
    expect(bank.shift).toBeNull();
    // Hoàn tiền mặt cho khoản chuyển khoản: tiền ra khỏi két.
    await pay(id, 'cash', -50_000, { corrects: bank.id });
    // Sửa bớt khoản tiền mặt bằng chuyển khoản: két không đổi.
    await pay(id, 'banking', -20_000, { corrects: cash.id });
    // Chủ, Quản lý ghi cũng vào két này.
    await http()
      .post(`/bookings/${id}/payments`)
      .set(auth('QL'))
      .send({
        requestId: randomUUID(),
        kind: 'extra',
        method: 'cash',
        amountVnd: 10_000,
      })
      .expect(201);
    const c = await current();
    expect(c).toMatchObject({
      cashInVnd: 510_000,
      cashOutVnd: 50_000,
      expensesVnd: 0,
    });
    expect(c.shift?.id).toBe(cash.shift);
  });

  it('khách sạn khác có két riêng, không thấy két nhau', async () => {
    const a = await booking();
    const b = await booking(hotelB);
    const pa = await pay(a, 'cash', 70_000);
    const pb = await pay(b, 'cash', 80_000, { hotelId: hotelB });
    expect(pa.shift).not.toBe(pb.shift);
    expect((await current('LT')).cashInVnd).toBe(70_000);
    expect((await current('LTB')).cashInVnd).toBe(80_000);
  });

  it('Kế toán không xem, không kết; Lễ tân không xem lại phiếu', async () => {
    await http().get('/cash-shifts/current').set(auth('KT')).expect(403);
    await addExpense('KT', {
      requestId: randomUUID(),
      amountVnd: 1_000,
      reason: 'x',
    }).expect(403);
    await close('KT', {
      requestId: randomUUID(),
      openingCashVnd: 0,
      countedCashVnd: 0,
      expected: { shiftId: null, cashInVnd: 0, cashOutVnd: 0, expensesVnd: 0 },
    }).expect(403);
    await http().get('/cash-shifts').set(auth('LT')).expect(403);
    await http().get('/cash-shifts').set(auth('KT')).expect(403);
    await http().get('/cash-shifts').set(auth('QL')).expect(200);
  });
});

describe('khoản chi', () => {
  beforeEach(closeAll);

  it('ghi, gửi lại không ghi trùng, mã dùng lại cho khoản khác thì 409', async () => {
    const requestId = randomUUID();
    const body = { requestId, amountVnd: 25_000, reason: '  Mua nước  ' };
    const first = (await addExpense('LT', body).expect(201))
      .body as CashExpense;
    expect(first).toMatchObject({
      amountVnd: 25_000,
      reason: 'Mua nước',
      createdBy: { code: 'LT' },
      voidedAt: null,
    });
    const again = (await addExpense('LT', body).expect(201))
      .body as CashExpense;
    expect(again.id).toBe(first.id);
    const reused = await addExpense('LT', { ...body, amountVnd: 1 }).expect(
      409,
    );
    expect(reused.body).toMatchObject({ errorCode: 'request_id_reused' });
    const c = await current();
    expect(c.expensesVnd).toBe(25_000);
    expect(c.expenses).toHaveLength(1);
    expect(c.shift).not.toBeNull();
  });

  it('gửi cùng mã song song: cả hai trả đúng một khoản, không mở két rỗng thừa', async () => {
    const body = {
      requestId: randomUUID(),
      amountVnd: 30_000,
      reason: 'Mua đá',
    };
    const results = await Promise.all(
      [0, 1, 2].map(() => addExpense('LT', body).then((r) => r)),
    );
    expect(results.map((r) => r.status)).toEqual([201, 201, 201]);
    const ids = new Set(results.map((r) => (r.body as CashExpense).id));
    expect(ids.size).toBe(1);
    const { rows } = await pool.query<{ expenses: string; open: string }>(
      `SELECT
         (SELECT count(*) FROM cash_expenses WHERE hotel_id = $1 AND request_id = $2)
           AS expenses,
         (SELECT count(*) FROM cash_shifts WHERE hotel_id = $1 AND closed_at IS NULL)
           AS open`,
      [hotelA, body.requestId],
    );
    expect(rows[0]).toEqual({ expenses: '1', open: '1' });
    expect((await current()).expensesVnd).toBe(30_000);
  });

  it('khách sạn khác dùng trùng mã yêu cầu vẫn ghi khoản của mình, không thấy khoản kia', async () => {
    const requestId = randomUUID();
    const body = { requestId, amountVnd: 25_000, reason: 'Mua nước' };
    const mine = (await addExpense('LT', body).expect(201)).body as CashExpense;
    const other = (await addExpense('LTB', body).expect(201))
      .body as CashExpense;
    expect(other.id).not.toBe(mine.id);
    expect(other.createdBy).toMatchObject({ code: 'LTB' });
    expect((await current('LTB')).expenses.map((e) => e.id)).toContain(
      other.id,
    );
  });

  it('chặn số tiền, lý do sai', async () => {
    for (const bad of [
      { amountVnd: 0, reason: 'a' },
      { amountVnd: 1.5, reason: 'a' },
      { amountVnd: 1_000, reason: '   ' },
      { amountVnd: 1_000, reason: 'x'.repeat(201) },
      { amountVnd: 1_000, reason: 'a\nb' },
      { amountVnd: 1_000 },
    ]) {
      await addExpense('LT', { requestId: randomUUID(), ...bad }).expect(400);
    }
  });

  it('huỷ giữ dòng gốc, không tính vào chi; huỷ lại không đổi gì', async () => {
    const expense = (
      await addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 40_000,
        reason: 'Ghi nhầm',
      }).expect(201)
    ).body as CashExpense;
    const voided = (await voidExpense('LT2', expense.id).expect(200))
      .body as CashExpense;
    expect(voided).toMatchObject({
      id: expense.id,
      amountVnd: 40_000,
      voidedBy: { code: 'LT2' },
    });
    expect(voided.voidedAt).not.toBeNull();
    const again = (await voidExpense('LT', expense.id).expect(200))
      .body as CashExpense;
    expect(again.voidedAt).toBe(voided.voidedAt);
    const c = await current();
    expect(c.expensesVnd).toBe(0);
    expect(c.expenses.map((e) => e.id)).toEqual([expense.id]);
    await voidExpense('LTB', expense.id).expect(404);
    await voidExpense('LT', randomUUID()).expect(404);
  });

  it('hai người huỷ cùng lúc: chỉ một lần huỷ, một dòng nhật ký, giữ người huỷ trước', async () => {
    const expense = (
      await addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 25_000,
        reason: 'Ghi nhầm',
      }).expect(201)
    ).body as CashExpense;
    const holder = await pool.connect();
    let calls: Promise<request.Response>[];
    try {
      await holder.query('BEGIN');
      await holder.query(
        'SELECT 1 FROM cash_expenses WHERE id = $1 FOR UPDATE',
        [expense.id],
      );
      calls = [voidExpense('LT', expense.id).then((r) => r)];
      await waitBlocked(1);
      calls.push(voidExpense('LT2', expense.id).then((r) => r));
      await waitBlocked(2);
      await holder.query('COMMIT');
    } finally {
      await holder.query('ROLLBACK');
      holder.release();
    }
    const [first, second] = await Promise.all(calls);
    expect([first.status, second.status]).toEqual([200, 200]);
    const voided = first.body as CashExpense;
    // LT gửi trước nên xếp hàng chờ khoá trước.
    expect(voided.voidedBy?.code).toBe('LT');
    expect(second.body).toMatchObject({
      voidedAt: voided.voidedAt,
      voidedBy: { code: 'LT' },
    });
    const { rows } = await pool.query<{ actorId: string }>(
      `SELECT actor_id AS "actorId" FROM audit_log
       WHERE action = 'cash_shift.expense_voided' AND details->>'expenseId' = $1`,
      [expense.id],
    );
    expect(rows).toEqual([{ actorId: IDS.LT }]);
  });

  it('nhật ký không chứa lý do', async () => {
    const expense = (
      await addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 12_000,
        reason: 'Lý do bí mật 123',
      }).expect(201)
    ).body as CashExpense;
    await voidExpense('LT', expense.id).expect(200);
    const { rows } = await pool.query<{ action: string; details: object }>(
      `SELECT action, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE 'cash_shift.%' AND details->>'expenseId' = $2`,
      [hotelA, expense.id],
    );
    expect(rows.map((r) => r.action).sort()).toEqual([
      'cash_shift.expense_recorded',
      'cash_shift.expense_voided',
    ]);
    expect(JSON.stringify(rows)).not.toContain('bí mật');
  });

  it('database chặn xoá, sửa khoản chi', async () => {
    const expense = (
      await addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 5_000,
        reason: 'Gửi xe',
      }).expect(201)
    ).body as CashExpense;
    await expect(
      pool.query('DELETE FROM cash_expenses WHERE id = $1', [expense.id]),
    ).rejects.toMatchObject({ constraint: 'cash_expenses_append_only' });
    await expect(
      pool.query('UPDATE cash_expenses SET amount_vnd = 1 WHERE id = $1', [
        expense.id,
      ]),
    ).rejects.toMatchObject({ constraint: 'cash_expenses_void_only' });
    await expect(
      pool.query(
        `UPDATE cash_expenses SET voided_at = now(), voided_by = $2, reason = 'khac'
         WHERE id = $1`,
        [expense.id, IDS.LT],
      ),
    ).rejects.toMatchObject({ constraint: 'cash_expenses_void_only' });
  });
});

describe('kết ca', () => {
  beforeEach(closeAll);

  it('tính thừa/thiếu, chốt số do database cộng; két sau bắt đầu từ 0', async () => {
    const id = await booking();
    await pay(id, 'cash', 600_000);
    const refunded = await pay(id, 'cash', 100_000);
    await pay(id, 'cash', -30_000, { corrects: refunded.id });
    await addExpense('LT', {
      requestId: randomUUID(),
      amountVnd: 45_000,
      reason: 'Mua đá',
    }).expect(201);
    const c = await current();
    const { body } = await close('LT', closeBody(c, 200_000, 820_000)).expect(
      201,
    );
    const slip = body as ClosedShift;
    // 200.000 + 700.000 - 30.000 - 45.000 = 825.000; đếm 820.000: thiếu 5.000.
    expect(slip).toMatchObject({
      id: c.shift!.id,
      openingCashVnd: 200_000,
      cashInVnd: 700_000,
      cashOutVnd: 30_000,
      expensesVnd: 45_000,
      expectedCashVnd: 825_000,
      countedCashVnd: 820_000,
      differenceVnd: -5_000,
      expenseCount: 1,
      closedBy: { code: 'LT' },
    });
    const next = await current();
    expect(next).toMatchObject({
      shift: null,
      cashInVnd: 0,
      expensesVnd: 0,
      expenses: [],
    });
    expect(next.previousClosedAt).toBe(slip.closedAt);
    // Tiền ghi sau vào két mới.
    const later = await pay(id, 'cash', 1_000);
    expect(later.shift).not.toBe(slip.id);
    const { rows } = await pool.query<{ action: string; details: object }>(
      `SELECT action, details FROM audit_log
       WHERE action = 'cash_shift.closed' AND target_id = $1`,
      [slip.id],
    );
    expect(rows).toHaveLength(1);
    expect(rows[0].details).toMatchObject({
      openingCashVnd: 200_000,
      countedCashVnd: 820_000,
      differenceVnd: -5_000,
    });
  });

  it('gửi lại cùng mã trả đúng phiếu cũ, không tạo phiếu thứ hai', async () => {
    const id = await booking();
    await pay(id, 'cash', 50_000);
    const c = await current();
    const body = closeBody(c, 0, 50_000);
    const first = (await close('LT', body).expect(201)).body as ClosedShift;
    const again = (await close('LT', body).expect(201)).body as ClosedShift;
    expect(again).toEqual(first);
    const reused = await close('LT', { ...body, countedCashVnd: 1 }).expect(
      409,
    );
    expect(reused.body).toMatchObject({ errorCode: 'request_id_reused' });
    const { rows } = await pool.query(
      'SELECT 1 FROM cash_shifts WHERE hotel_id = $1 AND close_request_id = $2',
      [hotelA, body.requestId],
    );
    expect(rows).toHaveLength(1);
  });

  it('khách sạn khác dùng trùng mã yêu cầu vẫn kết được két của mình', async () => {
    const requestId = randomUUID();
    const mine = (
      await close('LT', {
        ...closeBody(await current(), 0, 0),
        requestId,
      }).expect(201)
    ).body as ClosedShift;
    await pay(await booking(hotelB), 'cash', 30_000, { hotelId: hotelB });
    const c = await current('LTB');
    const other = (
      await close('LTB', {
        ...closeBody(c, 0, c.cashInVnd),
        requestId,
      }).expect(201)
    ).body as ClosedShift;
    expect(other.id).toBe(c.shift!.id);
    expect(other.id).not.toBe(mine.id);
    expect(other.closedBy).toMatchObject({ code: 'LTB' });
  });

  it('két đã đổi từ lúc xem thì 409, không chốt', async () => {
    const id = await booking();
    await pay(id, 'cash', 50_000);
    const c = await current();
    await pay(id, 'cash', 1_000);
    const changed = await close('LT', closeBody(c, 0, 50_000)).expect(409);
    expect(changed.body).toMatchObject({ errorCode: 'cash_shift_changed' });
    // Lúc xem chưa có két, nay đã có.
    const stale = await close('LT', {
      ...closeBody(c, 0, 0),
      expected: { shiftId: null, cashInVnd: 0, cashOutVnd: 0, expensesVnd: 0 },
    }).expect(409);
    expect(stale.body).toMatchObject({ errorCode: 'cash_shift_changed' });
    expect(await openShiftId()).toBe(c.shift!.id);
  });

  it('có khoản hoàn tiền mặt từ lúc xem thì 409, không chốt', async () => {
    const id = await booking();
    const paid = await pay(id, 'cash', 50_000);
    const c = await current();
    await pay(id, 'cash', -20_000, { corrects: paid.id });
    const changed = await close('LT', closeBody(c, 0, 50_000)).expect(409);
    expect(changed.body).toMatchObject({ errorCode: 'cash_shift_changed' });
    expect(await openShiftId()).toBe(c.shift!.id);
  });

  it('chưa ghi gì cả ca vẫn kết được (phiếu 0 đồng)', async () => {
    const c = await current();
    expect(c.shift).toBeNull();
    const slip = (await close('LT', closeBody(c, 100_000, 100_000)).expect(201))
      .body as ClosedShift;
    expect(slip).toMatchObject({
      cashInVnd: 0,
      expectedCashVnd: 100_000,
      differenceVnd: 0,
    });
  });

  it('hai người cùng kết một két: một phiếu, người sau 409', async () => {
    const id = await booking();
    await pay(id, 'cash', 10_000);
    const c = await current();
    const results = await Promise.all([
      closeNow('LT', closeBody(c, 0, 10_000)),
      closeNow('LT2', closeBody(c, 0, 10_000)),
    ]);
    expect(results.map((r) => r.status).sort((a, b) => a - b)).toEqual([
      201, 409,
    ]);
    const { rows } = await pool.query(
      'SELECT 1 FROM cash_shifts WHERE id = $1 AND closed_at IS NOT NULL',
      [c.shift!.id],
    );
    expect(rows).toHaveLength(1);
  });

  it('khoản chi của két đã kết không huỷ được; database chặn sửa, xoá phiếu', async () => {
    const expense = (
      await addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 9_000,
        reason: 'Pin',
      }).expect(201)
    ).body as CashExpense;
    const paid = await pay(await booking(), 'cash', 1_000);
    const c = await current();
    const slip = (await close('LT', closeBody(c, 9_000, 1_000)).expect(201))
      .body as ClosedShift;
    const blocked = await voidExpense('LT', expense.id).expect(409);
    expect(blocked.body).toMatchObject({ errorCode: 'cash_shift_closed' });
    await expect(
      pool.query(
        'UPDATE cash_shifts SET counted_cash_vnd = 9000 WHERE id = $1',
        [slip.id],
      ),
    ).rejects.toMatchObject({ constraint: 'cash_shift_closed' });
    await expect(
      pool.query('DELETE FROM cash_shifts WHERE id = $1', [slip.id]),
    ).rejects.toMatchObject({ constraint: 'cash_shifts_append_only' });
    // Tiền mặt không đổi két được (payments chỉ thêm).
    await expect(
      pool.query(`UPDATE payments SET cash_shift_id = NULL WHERE id = $1`, [
        paid.id,
      ]),
    ).rejects.toMatchObject({ constraint: 'payments_append_only' });
    // Thêm khoản chi thẳng vào két đã kết: trigger đưa sang két đang mở.
    const { rows } = await pool.query<{ shift: string }>(
      `INSERT INTO cash_expenses (hotel_id, shift_id, amount_vnd, reason, request_id,
         created_by)
       VALUES ($1, $2, 1000, 'x', $3, $4) RETURNING shift_id AS shift`,
      [hotelA, slip.id, randomUUID(), IDS.LT],
    );
    expect(rows[0].shift).not.toBe(slip.id);
  });

  it('chặn tiền đầu ca, tiền đếm sai', async () => {
    const c = await current();
    for (const bad of [
      { openingCashVnd: -1 },
      { countedCashVnd: 1.5 },
      { openingCashVnd: 1_000_000_001 },
    ]) {
      await close('LT', { ...closeBody(c, 0, 0), ...bad }).expect(400);
    }
  });
});

describe('ghi tiền đúng lúc kết ca', () => {
  beforeEach(closeAll);

  it('tiền đang ghi dở: kết ca chờ, rồi báo két đã đổi; kết lại thì có khoản đó', async () => {
    const id = await booking();
    await pay(id, 'cash', 10_000);
    const c = await current();
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const inFlight = await pay(id, 'cash', 5_000, { db: client });
      expect(inFlight.shift).toBe(c.shift!.id);
      const pending = closeNow('LT', closeBody(c, 0, 10_000));
      await waitBlocked();
      await client.query('COMMIT');
      const response = await pending;
      expect(response.status).toBe(409);
    } finally {
      client.release();
    }
    const now = await current();
    expect(now.cashInVnd).toBe(15_000);
    const slip = (await close('LT', closeBody(now, 0, 15_000)).expect(201))
      .body as ClosedShift;
    expect(slip.cashInVnd).toBe(15_000);
  });

  it('kết ca đang chạy: tiền và khoản chi ghi lúc đó chờ rồi vào két mới', async () => {
    const id = await booking();
    await pay(id, 'cash', 20_000);
    const shiftId = (await openShiftId())!;
    const closer = await pool.connect();
    let paid: Promise<{ id: string; shift: string | null }>;
    let spent: Promise<request.Response>;
    try {
      await closer.query('BEGIN');
      await closer.query('SELECT 1 FROM cash_shifts WHERE id = $1 FOR UPDATE', [
        shiftId,
      ]);
      await closer.query(
        `UPDATE cash_shifts SET closed_at = clock_timestamp(), closed_by = $2,
           close_request_id = $3, opening_cash_vnd = 0, counted_cash_vnd = 0
         WHERE id = $1`,
        [shiftId, IDS.LT, randomUUID()],
      );
      paid = pay(id, 'cash', 7_000);
      spent = addExpense('LT', {
        requestId: randomUUID(),
        amountVnd: 3_000,
        reason: 'Khăn giấy',
      }).then((r) => r);
      await waitBlocked(2);
      await closer.query('COMMIT');
    } finally {
      closer.release();
    }
    const later = await paid;
    expect((await spent).status).toBe(201);
    expect(later.shift).not.toBe(shiftId);
    const { rows } = await pool.query<{ cashIn: string; expenses: string }>(
      `SELECT cash_in_vnd AS "cashIn", expenses_vnd AS expenses
       FROM cash_shifts WHERE id = $1`,
      [shiftId],
    );
    expect(rows[0]).toEqual({ cashIn: '20000', expenses: '0' });
    const c = await current();
    expect(c).toMatchObject({ cashInVnd: 7_000, expensesVnd: 3_000 });
    expect(c.shift!.id).toBe(later.shift);
  });

  it('mỗi khoản tiền mặt mới thuộc đúng một két, tổng các két bằng tổng tiền mặt', async () => {
    const id = await booking();
    const writes: Promise<unknown>[] = [];
    for (let i = 0; i < 20; i++) {
      writes.push(pay(id, 'cash', 1_000 + i));
      if (i % 5 === 4) {
        writes.push(
          current('CHU').then((c) =>
            close('CHU', closeBody(c, 0, 0)).then((r) => r),
          ),
        );
      }
    }
    await Promise.all(writes);
    await closeAll();
    const { rows } = await pool.query<{ missing: string; total: string }>(
      `SELECT
         (SELECT count(*) FROM payments p WHERE p.booking_id = $1 AND p.cash_shift_id IS NULL)
           AS missing,
         (SELECT COALESCE(sum(amount_vnd), 0) FROM payments p WHERE p.booking_id = $1)
           - (SELECT COALESCE(sum(s.cash_in_vnd), 0) FROM cash_shifts s
              WHERE s.id IN (SELECT DISTINCT cash_shift_id FROM payments WHERE booking_id = $1))
           AS total`,
      [id],
    );
    expect(rows[0]).toEqual({ missing: '0', total: '0' });
  });
});

describe('Chủ, Quản lý xem lại phiếu', () => {
  it('danh sách mới trước, phân trang; chi tiết có khoản chi; khách sạn khác 404', async () => {
    await closeAll();
    await addExpense('LT', {
      requestId: randomUUID(),
      amountVnd: 15_000,
      reason: 'Mua bóng đèn',
    }).expect(201);
    const c = await current();
    const slip = (await close('LT', closeBody(c, 0, 0)).expect(201))
      .body as ClosedShift;
    const list = (
      await http().get('/cash-shifts').query({ limit: 2 }).set(auth('QL'))
    ).body as ClosedShift[];
    expect(list).toHaveLength(2);
    expect(list[0].id).toBe(slip.id);
    expect(list[0].seq).toBeGreaterThan(list[1].seq);
    const page = (
      await http()
        .get('/cash-shifts')
        .query({ limit: 1, before: String(list[0].seq) })
        .set(auth('QL'))
    ).body as ClosedShift[];
    expect(page[0].id).toBe(list[1].id);
    const detail = (
      await http().get(`/cash-shifts/${slip.id}`).set(auth('CHU')).expect(200)
    ).body as ClosedShiftDetail;
    expect(detail.expenses).toEqual([
      expect.objectContaining({ amountVnd: 15_000, reason: 'Mua bóng đèn' }),
    ]);
    // Khách sạn khác: không thấy.
    await pool.query(`UPDATE staff SET role = 'manager' WHERE id = $1`, [
      IDS.LTB,
    ]);
    const other = (
      await http().get('/cash-shifts').set(auth('LTB')).expect(200)
    ).body as ClosedShift[];
    expect(other.map((s) => s.id)).not.toContain(slip.id);
    await http().get(`/cash-shifts/${slip.id}`).set(auth('LTB')).expect(404);
    await pool.query(`UPDATE staff SET role = 'receptionist' WHERE id = $1`, [
      IDS.LTB,
    ]);
    // Két đang mở không phải phiếu.
    await addExpense('LT', {
      requestId: randomUUID(),
      amountVnd: 1_000,
      reason: 'x',
    }).expect(201);
    await http()
      .get(`/cash-shifts/${(await openShiftId())!}`)
      .set(auth('CHU'))
      .expect(404);
  });
});

describe('quyền xem chi tiết phiếu', () => {
  it('Lễ tân, Kế toán không mở được chi tiết phiếu đã kết', async () => {
    await closeAll();
    const slip = (
      await close('LT', closeBody(await current(), 0, 0)).expect(201)
    ).body as ClosedShift;
    for (const who of ['LT', 'KT'] as const) {
      await http().get(`/cash-shifts/${slip.id}`).set(auth(who)).expect(403);
    }
    await http().get(`/cash-shifts/${slip.id}`).set(auth('QL')).expect(200);
  });
});

describe('ghi chú thừa/thiếu', () => {
  beforeEach(closeAll);

  it('lưu cùng phiếu, không vào nhật ký; gửi lại phải đúng ghi chú', async () => {
    await pay(await booking(), 'cash', 50_000);
    const body = {
      ...closeBody(await current(), 0, 45_000),
      note: '  Thối nhầm bí mật  ',
    };
    const slip = (await close('LT', body).expect(201)).body as ClosedShift;
    expect(slip.note).toBe('Thối nhầm bí mật');
    expect((await close('LT', body).expect(201)).body).toEqual(slip);
    for (const note of ['Khác', undefined]) {
      const reused = await close('LT', { ...body, note }).expect(409);
      expect(reused.body).toMatchObject({ errorCode: 'request_id_reused' });
      expect(JSON.stringify(reused.body)).not.toContain('bí mật');
    }
    const detail = await http()
      .get(`/cash-shifts/${slip.id}`)
      .set(auth('QL'))
      .expect(200);
    expect(detail.body).toMatchObject({ note: 'Thối nhầm bí mật' });
    const { rows } = await pool.query(
      `SELECT * FROM audit_log WHERE action = 'cash_shift.closed' AND target_id = $1`,
      [slip.id],
    );
    expect(rows).toHaveLength(1);
    expect(JSON.stringify(rows)).not.toContain('bí mật');
    // Bất biến như phiếu.
    await expect(
      pool.query(`UPDATE cash_shifts SET close_note = 'x' WHERE id = $1`, [
        slip.id,
      ]),
    ).rejects.toMatchObject({ constraint: 'cash_shift_closed' });
  });

  it('app cũ không gửi ghi chú vẫn kết được; gửi lại kèm ghi chú thì 409', async () => {
    const body = closeBody(await current(), 0, 0);
    const slip = (await close('LT', body).expect(201)).body as ClosedShift;
    expect(slip.note).toBeNull();
    expect((await close('LT', body).expect(201)).body).toEqual(slip);
    await close('LT', { ...body, note: 'Thêm sau' }).expect(409);
  });

  it('chặn ghi chú sai; database cũng chặn', async () => {
    await pay(await booking(), 'cash', 1_000);
    const c = await current();
    for (const note of ['  ', 'a\nb', 'x'.repeat(201)]) {
      await close('LT', { ...closeBody(c, 0, 0), note }).expect(400);
      await expect(
        pool.query(
          `UPDATE cash_shifts SET closed_at = now(), closed_by = $2,
             close_request_id = $3, opening_cash_vnd = 0, counted_cash_vnd = 0,
             close_note = $4
           WHERE id = $1`,
          [c.shift!.id, IDS.LT, randomUUID(), note.trim()],
        ),
      ).rejects.toMatchObject({ constraint: 'cash_shifts_close_note' });
    }
    expect(await openShiftId()).toBe(c.shift!.id);
  });
});

describe('từng khoản tiền mặt của phiếu', () => {
  const payments = (who: Who, id: string, query: object = {}) =>
    http().get(`/cash-shifts/${id}/payments`).query(query).set(auth(who));

  it('đủ khoản tiền mặt của ca, kèm mã đơn, không thông tin khách; phân trang', async () => {
    await closeAll();
    const id = await booking();
    const {
      rows: [{ code }],
    } = await pool.query<{ code: string }>(
      `UPDATE bookings SET guest_full_name = 'Nguyen Van Kin'
       WHERE id = $1 RETURNING code`,
      [id],
    );
    // Cùng một transaction: created_at bằng nhau, chia trang vẫn không sót, không lặp.
    const client = await pool.connect();
    const paid: string[] = [];
    try {
      await client.query('BEGIN');
      for (const amount of [100_000, 200_000, 300_000]) {
        paid.push((await pay(id, 'cash', amount, { db: client })).id);
      }
      await client.query('COMMIT');
    } finally {
      client.release();
    }
    const bank = await pay(id, 'banking', 900_000);
    paid.push((await pay(id, 'cash', -40_000, { corrects: paid[0] })).id);
    paid.push((await pay(id, 'cash', -50_000, { corrects: bank.id })).id);
    const open = await openShiftId();
    await payments('QL', open!).expect(404);
    const slip = (
      await close('LT', closeBody(await current(), 0, 510_000)).expect(201)
    ).body as ClosedShift;
    // Khoản ghi sau khi kết thuộc két mới.
    const later = await pay(id, 'cash', 7_000);

    const all = (await payments('QL', slip.id).expect(200))
      .body as ShiftPayment[];
    expect(all.map((p) => p.id).sort()).toEqual([...paid].sort());
    expect(all.slice(3).map((p) => p.amountVnd)).toEqual([-40_000, -50_000]);
    expect(all.reduce((sum, p) => sum + p.amountVnd, 0)).toBe(
      slip.cashInVnd - slip.cashOutVnd,
    );
    for (const p of all) {
      expect(Object.keys(p).sort()).toEqual([
        'amountVnd',
        'bookingCode',
        'createdAt',
        'id',
        'kind',
      ]);
      expect(p).toMatchObject({ bookingCode: code, kind: 'booking' });
    }

    const paged: ShiftPayment[] = [];
    for (;;) {
      const page = (
        await payments('CHU', slip.id, {
          limit: 2,
          after: paged.at(-1)?.id,
        }).expect(200)
      ).body as ShiftPayment[];
      paged.push(...page);
      if (page.length < 2) break;
    }
    expect(paged).toEqual(all);
    await payments('QL', slip.id, { after: later.id }).expect(400);
    await payments('QL', slip.id, { limit: 101 }).expect(400);
  });

  it('chỉ ai xem được phiếu; khách sạn khác 404', async () => {
    const [slip] = (
      await http().get('/cash-shifts').query({ limit: 1 }).set(auth('QL'))
    ).body as ClosedShift[];
    await payments('LT', slip.id).expect(403);
    await payments('KT', slip.id).expect(403);
    await payments('QL', randomUUID()).expect(404);
    await pool.query(`UPDATE staff SET role = 'manager' WHERE id = $1`, [
      IDS.LTB,
    ]);
    await payments('LTB', slip.id).expect(404);
    await pool.query(`UPDATE staff SET role = 'receptionist' WHERE id = $1`, [
      IDS.LTB,
    ]);
  });
});

describe('quyền đọc lại trong transaction', () => {
  it('Lễ tân bị đổi sang Kế toán trong lúc chờ: không kết được, không có phiếu', async () => {
    await closeAll();
    const id = await booking();
    await pay(id, 'cash', 3_000);
    const c = await current('LT2');
    const holder = await pool.connect();
    let pending: Promise<request.Response>;
    try {
      await holder.query('BEGIN');
      await holder.query('SELECT 1 FROM staff WHERE id = $1 FOR UPDATE', [
        IDS.LT2,
      ]);
      pending = closeNow('LT2', closeBody(c, 0, 3_000));
      await waitBlocked();
      await holder.query(`UPDATE staff SET role = 'accountant' WHERE id = $1`, [
        IDS.LT2,
      ]);
      await holder.query('COMMIT');
    } finally {
      holder.release();
    }
    expect((await pending).status).toBe(403);
    expect(await openShiftId()).toBe(c.shift!.id);
    await pool.query(`UPDATE staff SET role = 'receptionist' WHERE id = $1`, [
      IDS.LT2,
    ]);
  });
});
