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
const RATE = {
  hourFirstHours: 2,
  hourFirstVnd: 150_000,
  hourExtraVnd: 50_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
};

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
let deluxe: string;
let standard: string;
let typeB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const as = (who: string) => ({
  list: () =>
    http()
      .get('/hotel/room-rates')
      .set('Authorization', `Bearer ${tokens[who]}`),
  put: (roomTypeId: string, body: unknown) =>
    http()
      .put(`/hotel/room-rates/${roomTypeId}`)
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body as object),
  remove: (roomTypeId: string, query = '') =>
    http()
      .delete(`/hotel/room-rates/${roomTypeId}${query}`)
      .set('Authorization', `Bearer ${tokens[who]}`),
});
const auditOf = async (hotelId: string) =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_type: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_type, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE 'hotel.%' ORDER BY id`,
      [hotelId],
    )
  ).rows;
const rateRow = async (roomTypeId: string) =>
  (
    await pool.query(
      `SELECT hotel_id, hour_first_hours, hour_first_vnd::int, hour_extra_vnd::int,
              night_vnd::int, day_vnd::int
       FROM room_type_rates WHERE room_type_id = $1`,
      [roomTypeId],
    )
  ).rows[0] as Record<string, unknown> | undefined;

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
  const { rows: types } = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name, sort_order) VALUES
       ($1, 'DELUXE', 'Deluxe', 2), ($1, 'STANDARD', 'Standard', 1),
       ($2, 'STANDARD', 'Standard B', 1)
     RETURNING id`,
    [hotelA, hotelB],
  );
  [deluxe, standard, typeB] = types.map((r) => r.id);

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
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    ids[code] = added[0].id;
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

describe('GET /hotel/room-rates', () => {
  it('mọi vai trò xem được, chỉ hạng của khách sạn mình, hạng chưa có giá là null', async () => {
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      expect((await as(who).list().expect(200)).body).toEqual([
        {
          roomTypeId: standard,
          code: 'STANDARD',
          name: 'Standard',
          description: '',
          amenities: [],
          rate: null,
        },
        {
          roomTypeId: deluxe,
          code: 'DELUXE',
          name: 'Deluxe',
          description: '',
          amenities: [],
          rate: null,
        },
      ]);
    }
  });

  it('chưa đăng nhập thì 401', async () => {
    await http().get('/hotel/room-rates').expect(401);
  });
});

describe('PUT /hotel/room-rates/:roomTypeId', () => {
  it('chủ thêm giá mới, quản lý sửa, có nhật ký, không đổi thì không ghi', async () => {
    expect((await as('CHU').put(standard, RATE).expect(200)).body).toEqual({
      roomTypeId: standard,
      code: 'STANDARD',
      name: 'Standard',
      description: '',
      amenities: [],
      rate: RATE,
    });
    expect(await rateRow(standard)).toEqual({
      hotel_id: hotelA,
      hour_first_hours: 2,
      hour_first_vnd: 150_000,
      hour_extra_vnd: 50_000,
      night_vnd: 300_000,
      day_vnd: 450_000,
    });

    const changed = { ...RATE, nightVnd: 350_000, dayVnd: 0 };
    await as('QL').put(standard, changed).expect(200);
    // Gửi lại y hệt: không ghi nhật ký.
    await as('QL').put(standard, changed).expect(200);

    const list = (await as('LT').list().expect(200)).body as {
      roomTypeId: string;
      rate: unknown;
    }[];
    expect(list.find((r) => r.roomTypeId === standard)?.rate).toEqual(changed);
    expect(list.find((r) => r.roomTypeId === deluxe)?.rate).toBeNull();

    expect(await auditOf(hotelA)).toEqual([
      {
        action: 'hotel.room_rate_updated',
        actor_id: ids.CHU,
        target_type: 'room_type',
        target_id: standard,
        details: {
          hourFirstHoursFrom: null,
          hourFirstHoursTo: 2,
          hourFirstVndFrom: null,
          hourFirstVndTo: 150_000,
          hourExtraVndFrom: null,
          hourExtraVndTo: 50_000,
          nightVndFrom: null,
          nightVndTo: 300_000,
          dayVndFrom: null,
          dayVndTo: 450_000,
        },
      },
      {
        action: 'hotel.room_rate_updated',
        actor_id: ids.QL,
        target_type: 'room_type',
        target_id: standard,
        details: {
          nightVndFrom: 300_000,
          nightVndTo: 350_000,
          dayVndFrom: 450_000,
          dayVndTo: 0,
        },
      },
    ]);
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('lễ tân, kế toán không sửa được; chưa đăng nhập 401', async () => {
    for (const who of ['LT', 'KT']) {
      await as(who).put(deluxe, RATE).expect(403);
    }
    await http().put(`/hotel/room-rates/${deluxe}`).send(RATE).expect(401);
    expect(await rateRow(deluxe)).toBeUndefined();
  });

  it('hạng của khách sạn khác hoặc không tồn tại thì 404, không ghi gì', async () => {
    await as('CHU').put(typeB, RATE).expect(404);
    await as('CHUB').put(standard, RATE).expect(404);
    await as('CHU')
      .put('00000000-0000-4000-8000-000000000000', RATE)
      .expect(404);
    expect(await rateRow(typeB)).toBeUndefined();
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('mã hạng sai dạng thì 400', async () => {
    await as('CHU').put('khong-phai-uuid', RATE).expect(400);
  });

  it('giá trị sai thì 400, không đổi gì', async () => {
    const before = await rateRow(standard);
    const auditBefore = (await auditOf(hotelA)).length;
    for (const body of [
      {},
      { ...RATE, nightVnd: undefined },
      { ...RATE, hourFirstHours: 0 },
      { ...RATE, hourFirstHours: 25 },
      { ...RATE, hourFirstVnd: -1 },
      { ...RATE, hourExtraVnd: 1000.5 },
      { ...RATE, nightVnd: '300000' },
      { ...RATE, dayVnd: null },
      { ...RATE, dayVnd: 1_000_000_001 },
      { ...RATE, hotelId: hotelB },
      [RATE],
    ]) {
      await as('CHU').put(standard, body).expect(400);
    }
    expect(await rateRow(standard)).toEqual(before);
    expect(await auditOf(hotelA)).toHaveLength(auditBefore);
  });

  it('giá trị biên hợp lệ', async () => {
    const edge = {
      hourFirstHours: 24,
      hourFirstVnd: 0,
      hourExtraVnd: 1_000_000_000,
      nightVnd: 0,
      dayVnd: 1_000_000_000,
    };
    expect((await as('CHU').put(deluxe, edge).expect(200)).body).toMatchObject({
      rate: edge,
    });
    expect(await rateRow(deluxe)).toMatchObject({ hour_first_hours: 24 });
  });
});

describe('DELETE /hotel/room-rates/:roomTypeId', () => {
  const deletedAudit = async () =>
    (await auditOf(hotelA)).filter(
      (r) => r.action === 'hotel.room_rate_deleted',
    );

  it('lễ tân, kế toán không xoá được; chưa đăng nhập 401', async () => {
    await as('CHU').put(standard, RATE).expect(200);
    for (const who of ['LT', 'KT']) {
      await as(who).remove(standard).expect(403);
    }
    await http().delete(`/hotel/room-rates/${standard}`).expect(401);
    expect(await rateRow(standard)).toBeDefined();
  });

  it('hạng của khách sạn khác hoặc không tồn tại thì 404; mã sai dạng 400', async () => {
    await pool.query(
      `INSERT INTO room_type_rates (room_type_id, hotel_id, hour_first_hours,
         hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 2, 100000, 40000, 200000, 300000)
       ON CONFLICT (room_type_id) DO NOTHING`,
      [typeB, hotelB],
    );
    const auditBefore = (await auditOf(hotelA)).length;
    await as('CHU').remove(typeB).expect(404);
    await as('CHUB').remove(standard).expect(404);
    await as('CHU').remove('00000000-0000-4000-8000-000000000000').expect(404);
    await as('CHU').remove('khong-phai-uuid').expect(400);
    expect(await rateRow(standard)).toBeDefined();
    expect(await rateRow(typeB)).toBeDefined();
    expect(await auditOf(hotelA)).toHaveLength(auditBefore);
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('quản lý xoá giá, hạng về null, có nhật ký; xoá lại thì không ghi', async () => {
    expect((await as('QL').remove(standard).expect(200)).body).toEqual({
      roomTypeId: standard,
      code: 'STANDARD',
      name: 'Standard',
      description: '',
      amenities: [],
      rate: null,
    });
    expect(await rateRow(standard)).toBeUndefined();
    await as('CHU').remove(standard).expect(200);

    const list = (await as('LT').list().expect(200)).body as {
      roomTypeId: string;
      rate: unknown;
    }[];
    expect(list.find((r) => r.roomTypeId === standard)?.rate).toBeNull();
    // Hạng khác giữ nguyên giá.
    expect(list.find((r) => r.roomTypeId === deluxe)?.rate).not.toBeNull();

    expect(await deletedAudit()).toEqual([
      {
        action: 'hotel.room_rate_deleted',
        actor_id: ids.QL,
        target_type: 'room_type',
        target_id: standard,
        details: {
          hourFirstHoursFrom: 2,
          hourFirstHoursTo: null,
          hourFirstVndFrom: 150_000,
          hourFirstVndTo: null,
          hourExtraVndFrom: 50_000,
          hourExtraVndTo: null,
          nightVndFrom: 300_000,
          nightVndTo: null,
          dayVndFrom: 450_000,
          dayVndTo: null,
        },
      },
    ]);
  });

  it('chủ xoá được; đặt lại giá sau khi xoá thì giá cũ là null', async () => {
    await as('CHU').remove(deluxe).expect(200);
    expect(await rateRow(deluxe)).toBeUndefined();
    await as('CHU').put(deluxe, RATE).expect(200);
    const last = (await auditOf(hotelA)).at(-1);
    expect(last).toMatchObject({
      action: 'hotel.room_rate_updated',
      target_id: deluxe,
      details: { nightVndFrom: null, nightVndTo: 300_000 },
    });
  });

  it('giá đã đổi từ lúc người sửa mở form thì 409, không đè', async () => {
    const changed = { ...RATE, nightVnd: 350_000 };
    await as('CHU')
      .put(deluxe, { ...changed, expected: RATE })
      .expect(200);
    const before = (await auditOf(hotelA)).length;

    const stale = { ...RATE, hourFirstVnd: 160_000, expected: RATE };
    const res = await as('QL').put(deluxe, stale).expect(409);
    expect(res.body).toMatchObject({ errorCode: 'price_changed' });
    // Tưởng hạng chưa có giá cũng bị chặn.
    await as('QL')
      .put(deluxe, { ...RATE, expected: null })
      .expect(409);
    expect(await rateRow(deluxe)).toMatchObject({ night_vnd: 350_000 });
    expect(await auditOf(hotelA)).toHaveLength(before);

    // Gửi lại lệnh đã ghi (mất phản hồi) vẫn thành công.
    await as('CHU')
      .put(deluxe, { ...changed, expected: RATE })
      .expect(200);
    const res2 = await as('CHU').put(deluxe, { ...RATE, expected: changed });
    expect(res2.status).toBe(200);
    expect(res2.body).toMatchObject({ rate: RATE });
    expect(res2.body).not.toHaveProperty('rate.expected');
  });

  it('người sau chờ khoá xong phải thấy giá người trước vừa ghi: 409', async () => {
    const other = await pool.connect();
    try {
      await other.query('BEGIN');
      await other.query(
        'SELECT 1 FROM room_types WHERE id = $1 FOR NO KEY UPDATE',
        [deluxe],
      );
      await other.query(
        'UPDATE room_type_rates SET night_vnd = 350000 WHERE room_type_id = $1',
        [deluxe],
      );
      const pending = as('QL')
        .put(deluxe, { ...RATE, hourFirstVnd: 160_000, expected: RATE })
        .then((res) => res);
      await vi.waitFor(async () => {
        const { rows } = await pool.query(
          `SELECT 1 FROM pg_stat_activity
           WHERE datname = current_database() AND wait_event_type = 'Lock'`,
        );
        expect(rows).toHaveLength(1);
      }, 5_000);
      await other.query('COMMIT');
      expect((await pending).status).toBe(409);
    } finally {
      // Sau COMMIT thì không làm gì; lỗi giữa chừng thì nhả khoá trước khi trả kết nối.
      await other.query('ROLLBACK');
      other.release();
    }
    expect(await rateRow(deluxe)).toMatchObject({ night_vnd: 350_000 });
  });

  it('xoá với giá đã cũ thì 409, đúng giá đang có thì xoá', async () => {
    await as('CHU').put(deluxe, RATE).expect(200);
    const res = await as('QL')
      .remove(deluxe, '?expected=2,150000,50000,299000,450000')
      .expect(409);
    expect(res.body).toMatchObject({ errorCode: 'price_changed' });
    expect(await rateRow(deluxe)).toMatchObject({ night_vnd: 300_000 });
    await as('QL').remove(deluxe, '?expected=abc').expect(400);
    await as('QL')
      .remove(deluxe, '?expected=2,150000,50000,300000,450000')
      .expect(200);
    expect(await rateRow(deluxe)).toBeUndefined();
  });
});
