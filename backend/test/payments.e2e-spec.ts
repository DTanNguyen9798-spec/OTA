import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const list = (who: string, id: string) =>
  http().get(`/bookings/${id}/payments`).set(auth(who));
const setPrice = (who: string, id: string, body: object) =>
  http().put(`/bookings/${id}/price`).set(auth(who)).send(body);
const pay = (who: string, id: string, body: object) =>
  http().post(`/bookings/${id}/payments`).set(auth(who)).send(body);
const correct = (who: string, id: string, body: object) =>
  http().post(`/bookings/${id}/payments/corrections`).set(auth(who)).send(body);

const auditOf = async (hotelId: string) =>
  (
    await pool.query<{
      action: string;
      target_id: string;
      details: Record<string, unknown>;
    }>(
      `SELECT action, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND (action LIKE 'payment.%' OR action = 'booking.price_updated')
       ORDER BY id`,
      [hotelId],
    )
  ).rows;

async function booking(
  hotelId: string,
  status: 'confirmed' | 'held' = 'confirmed',
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status, hold_expires_at)
     VALUES ($1, 'zalo', $2, now() + interval '10 minutes') RETURNING id`,
    [hotelId, status],
  );
  return rows[0].id;
}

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

  const staff: [string, string, string, StaffRole][] = [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['CHUB', hotelB, 'KSB', 'owner'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, passwordHash],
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

describe('Giá thật', () => {
  it('quầy ghi ba số, database tự tính khách trả, nhật ký có cũ và mới', async () => {
    const id = await booking(hotelA);
    const body = {
      listPriceVnd: 300_000,
      hotelDiscountVnd: 20_000,
      channelDiscountVnd: null,
    };
    const { body: price } = await setPrice('LT', id, body).expect(200);
    // Kênh bù chưa biết thì khách trả cũng chưa biết: không đoán bằng 0.
    expect(price).toEqual({ ...body, guestTotalVnd: null });

    await setPrice('LT', id, { ...body, channelDiscountVnd: 0 })
      .expect(200)
      .expect(({ body: p }) => expect(p.guestTotalVnd).toBe(280_000));
    // Gửi lại y nguyên: không ghi nhật ký.
    await setPrice('LT', id, { ...body, channelDiscountVnd: 0 }).expect(200);

    const logs = (await auditOf(hotelA)).filter((l) => l.target_id === id);
    expect(logs.map((l) => l.action)).toEqual([
      'booking.price_updated',
      'booking.price_updated',
    ]);
    expect(logs[1].details).toMatchObject({
      channelDiscountVndFrom: null,
      channelDiscountVndTo: 0,
      listPriceVndTo: 300_000,
    });
  });

  it('hai người sửa giá: người sau với số cũ bị 409, gửi lại lệnh đã ghi vẫn 200', async () => {
    const id = await booking(hotelA);
    const price = (
      listPriceVnd: number | null,
      hotelDiscountVnd: number | null = null,
      channelDiscountVnd: number | null = null,
    ) => ({ listPriceVnd, hotelDiscountVnd, channelDiscountVnd });
    const first = { ...price(300_000), expected: price(null) };
    await setPrice('LT', id, first).expect(200);
    await setPrice('QL', id, { ...price(250_000), expected: price(null) })
      .expect(409)
      .expect(({ body }) => expect(body.errorCode).toBe('price_changed'));
    expect((await list('LT', id)).body.price.listPriceVnd).toBe(300_000);
    await setPrice('LT', id, first).expect(200);
    await setPrice('QL', id, {
      ...price(250_000, 0),
      expected: price(300_000),
    }).expect(200);
    // Khác nhau giữa chưa biết và 0 cũng là khác.
    await setPrice('LT', id, {
      ...price(200_000),
      expected: price(250_000),
    }).expect(409);
    // App cũ không gửi `expected`: như trước.
    await setPrice('LT', id, price(200_000)).expect(200);
    await setPrice('LT', id, {
      ...price(1),
      expected: { listPriceVnd: 1 },
    }).expect(400);

    const statuses = await Promise.all(
      ['LT', 'QL'].map(
        async (who, i) =>
          (
            await setPrice(who, id, {
              ...price(400_000 + i),
              expected: price(200_000),
            })
          ).status,
      ),
    );
    expect(statuses.sort((a, b) => a - b)).toEqual([200, 409]);
  });

  it('chặn số sai, giảm quá giá, thiếu trường', async () => {
    const id = await booking(hotelA);
    const ok = {
      listPriceVnd: 100_000,
      hotelDiscountVnd: 0,
      channelDiscountVnd: 0,
    };
    await setPrice('LT', id, { ...ok, listPriceVnd: -1 }).expect(400);
    await setPrice('LT', id, { ...ok, listPriceVnd: 1.5 }).expect(400);
    await setPrice('LT', id, {
      ...ok,
      hotelDiscountVnd: 60_000,
      channelDiscountVnd: 50_000,
    }).expect(400);
    await setPrice('LT', id, { listPriceVnd: 100_000 }).expect(400);
  });

  it('giữ chỗ chưa xác nhận thì không ghi được', async () => {
    const id = await booking(hotelA, 'held');
    await setPrice('LT', id, {
      listPriceVnd: 1,
      hotelDiscountVnd: 0,
      channelDiscountVnd: 0,
    }).expect(409);
  });
});

describe('Khoản thu', () => {
  it('ghi tiền mặt, chuyển khoản, thu thêm; xem lại có tổng theo loại', async () => {
    const id = await booking(hotelA);
    const cash = await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 200_000,
    }).expect(201);
    expect(cash.body).toMatchObject({
      kind: 'booking',
      method: 'cash',
      amountVnd: 200_000,
      correctsId: null,
    });
    await pay('QL', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'banking',
      amountVnd: 100_000,
    }).expect(201);
    await pay('CHU', id, {
      requestId: randomUUID(),
      kind: 'extra',
      method: 'cash',
      amountVnd: 50_000,
    }).expect(201);

    const { body } = await list('KT', id).expect(200);
    expect(body.payments).toHaveLength(3);
    expect(body.collected).toEqual({ bookingVnd: 300_000, extraVnd: 50_000 });

    // Đối soát đọc đúng số này.
    const { rows } = await pool.query(
      `SELECT hotel_collected_vnd::int AS b, extra_collected_vnd::int AS e
       FROM booking_settlement WHERE booking_id = $1`,
      [id],
    );
    expect(rows[0]).toEqual({ b: 300_000, e: 50_000 });

    const logs = (await auditOf(hotelA)).filter((l) => l.target_id === id);
    expect(logs.map((l) => l.action)).toEqual([
      'payment.recorded',
      'payment.recorded',
      'payment.recorded',
    ]);
    expect(logs[0].details).toEqual({
      paymentId: cash.body.id,
      kind: 'booking',
      method: 'cash',
      amountVnd: 200_000,
    });
  });

  it('gửi lại cùng mã yêu cầu không ghi trùng; mã đã dùng cho khoản khác thì 409', async () => {
    const id = await booking(hotelA);
    const body = {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 70_000,
    };
    const first = await pay('LT', id, body).expect(201);
    const again = await pay('LT', id, body).expect(201);
    expect(again.body.id).toBe(first.body.id);
    await pay('LT', id, { ...body, amountVnd: 80_000 }).expect(409);
    const other = await booking(hotelA);
    await pay('LT', other, body).expect(409);
    expect((await list('LT', id)).body.payments).toHaveLength(1);
    expect(
      (await auditOf(hotelA)).filter((l) => l.target_id === id),
    ).toHaveLength(1);
  });

  it('chặn số không dương, sai loại; giữ chỗ chưa xác nhận thì 409', async () => {
    const id = await booking(hotelA);
    const ok = {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 1,
    };
    await pay('LT', id, { ...ok, amountVnd: 0 }).expect(400);
    await pay('LT', id, { ...ok, amountVnd: -5 }).expect(400);
    await pay('LT', id, { ...ok, method: 'debt' }).expect(400);
    await pay('LT', id, { ...ok, requestId: 'x' }).expect(400);
    await pay('LT', await booking(hotelA, 'held'), ok).expect(409);
  });

  it('hoàn/sửa bớt là dòng âm trỏ về khoản gốc, không vượt số đã thu', async () => {
    const id = await booking(hotelA);
    const { body: original } = await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'extra',
      method: 'banking',
      amountVnd: 100_000,
    }).expect(201);
    const fix = {
      requestId: randomUUID(),
      correctsId: original.id,
      method: 'cash',
      amountVnd: 40_000,
    };
    const { body: row } = await correct('LT', id, fix).expect(201);
    expect(row).toMatchObject({
      kind: 'extra',
      amountVnd: -40_000,
      correctsId: original.id,
    });
    // Gửi lại: không ghi trùng.
    expect((await correct('LT', id, fix).expect(201)).body.id).toBe(row.id);
    await correct('LT', id, {
      ...fix,
      requestId: randomUUID(),
      amountVnd: 60_001,
    })
      .expect(409)
      .expect(({ body }) => expect(body.errorCode).toBe('over_corrected'));
    // Không sửa dòng điều chỉnh.
    await correct('LT', id, {
      ...fix,
      requestId: randomUUID(),
      correctsId: row.id,
    }).expect(400);
    // Khoản của booking khác: 404.
    await correct('LT', await booking(hotelA), {
      ...fix,
      requestId: randomUUID(),
    }).expect(404);

    expect((await list('LT', id)).body.collected).toEqual({
      bookingVnd: 0,
      extraVnd: 60_000,
    });
    const logs = (await auditOf(hotelA)).filter((l) => l.target_id === id);
    expect(logs.map((l) => l.action)).toEqual([
      'payment.recorded',
      'payment.corrected',
    ]);
  });
});

describe('Mã yêu cầu của lần hoàn/sửa bớt', () => {
  it('dùng lại mã với số tiền khác thì 409, không trả nhầm dòng cũ', async () => {
    const id = await booking(hotelA);
    const { body: original } = await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 100_000,
    }).expect(201);
    const fix = {
      requestId: randomUUID(),
      correctsId: (original as { id: string }).id,
      method: 'cash',
      amountVnd: 40_000,
    };
    await correct('LT', id, fix).expect(201);
    const reused = await correct('LT', id, {
      ...fix,
      amountVnd: 50_000,
    }).expect(409);
    expect(reused.body).toMatchObject({ errorCode: 'request_id_reused' });
    expect((await list('LT', id)).body.collected.bookingVnd).toBe(60_000);
  });
});

describe('Quyền và khách sạn', () => {
  it('Kế toán chỉ xem; khách sạn khác 404; chưa đăng nhập 401', async () => {
    const id = await booking(hotelA);
    const pay1 = {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 1,
    };
    await list('KT', id).expect(200);
    await pay('KT', id, pay1).expect(403);
    await setPrice('KT', id, {
      listPriceVnd: 1,
      hotelDiscountVnd: 0,
      channelDiscountVnd: 0,
    }).expect(403);
    await correct('KT', id, { ...pay1, correctsId: randomUUID() }).expect(403);

    await list('CHUB', id).expect(404);
    await pay('CHUB', id, pay1).expect(404);
    await setPrice('CHUB', id, {
      listPriceVnd: 1,
      hotelDiscountVnd: 0,
      channelDiscountVnd: 0,
    }).expect(404);
    await http().get(`/bookings/${id}/payments`).expect(401);
    expect((await list('LT', id)).body.payments).toHaveLength(0);
    expect(await auditOf(hotelB)).toHaveLength(0);
  });
});

describe('Khoá sửa giá', () => {
  const price = {
    listPriceVnd: 200_000,
    hotelDiscountVnd: 0,
    channelDiscountVnd: 0,
  };

  it('đã có khoản thu: Lễ tân 403, Quản lý và Chủ sửa được', async () => {
    const id = await booking(hotelA);
    await setPrice('LT', id, price).expect(200);
    await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 1,
    }).expect(201);
    await setPrice('LT', id, { ...price, listPriceVnd: 150_000 })
      .expect(403)
      .expect(({ body }) => expect(body.errorCode).toBe('price_locked'));
    await setPrice('QL', id, { ...price, listPriceVnd: 150_000 }).expect(200);
    await setPrice('CHU', id, { ...price, listPriceVnd: 160_000 }).expect(200);
    expect((await list('LT', id)).body.price.listPriceVnd).toBe(160_000);
  });

  it('booking đã huỷ: Lễ tân 403, Quản lý sửa được', async () => {
    const id = await booking(hotelA);
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      id,
    ]);
    await setPrice('LT', id, price).expect(403);
    await setPrice('QL', id, price).expect(200);
  });
});

describe('Chỗ giữ bị bỏ', () => {
  it('chưa từng xác nhận thì không nhận giá hay khoản thu', async () => {
    const id = await booking(hotelA, 'held');
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      id,
    ]);
    const refused = ({ body }: { body: { errorCode?: string } }) =>
      expect(body.errorCode).toBe('booking_not_payable');
    await setPrice('CHU', id, {
      listPriceVnd: 100_000,
      hotelDiscountVnd: null,
      channelDiscountVnd: null,
    })
      .expect(409)
      .expect(refused);
    await pay('CHU', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 100_000,
    })
      .expect(409)
      .expect(refused);
  });
});

describe('Đồng thời', () => {
  it('hai lần hoàn cùng lúc không vượt số đã thu', async () => {
    const id = await booking(hotelA);
    const { body: original } = await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 100_000,
    }).expect(201);
    const fix = () =>
      correct('LT', id, {
        requestId: randomUUID(),
        correctsId: original.id,
        method: 'cash',
        amountVnd: 60_000,
      });
    const statuses = (await Promise.all([fix(), fix(), fix()]))
      .map((r) => r.status)
      .sort((a, b) => a - b);
    expect(statuses).toEqual([201, 409, 409]);
    expect((await list('LT', id)).body.collected.bookingVnd).toBe(40_000);
  });

  it('cùng requestId gửi đồng thời chỉ ghi một khoản', async () => {
    const id = await booking(hotelA);
    const body = {
      requestId: randomUUID(),
      kind: 'extra',
      method: 'banking',
      amountVnd: 30_000,
    };
    const responses = await Promise.all(
      Array.from({ length: 5 }, () => pay('LT', id, body)),
    );
    expect(responses.map((r) => r.status)).toEqual([201, 201, 201, 201, 201]);
    expect(
      new Set(responses.map((r) => (r.body as { id: string }).id)).size,
    ).toBe(1);
    expect((await list('LT', id)).body.payments).toHaveLength(1);
    expect(
      (await auditOf(hotelA)).filter((l) => l.target_id === id),
    ).toHaveLength(1);
  });
});
