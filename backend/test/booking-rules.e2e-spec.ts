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
const DEFAULTS = { maxHours: 8, bookableDays: 3, dayLastStartHour: 27 };

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const as = (who: string) => ({
  get: () =>
    http()
      .get('/hotel/booking-rules')
      .set('Authorization', `Bearer ${tokens[who]}`),
  patch: (body: object) =>
    http()
      .patch('/hotel/booking-rules')
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body),
});
const auditOf = async (hotelId: string) =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE 'hotel.%' ORDER BY id`,
      [hotelId],
    )
  ).rows;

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

describe('GET /hotel/booking-rules', () => {
  it('khách sạn chưa cài thì trả mặc định 03:00 / 8 / 3', async () => {
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      expect((await as(who).get().expect(200)).body).toEqual(DEFAULTS);
    }
  });

  it('chưa đăng nhập thì 401', async () => {
    await http().get('/hotel/booking-rules').expect(401);
  });
});

describe('PATCH /hotel/booking-rules', () => {
  it('chủ và quản lý sửa được, chỉ sửa khách sạn của mình, có nhật ký', async () => {
    const response = await as('CHU')
      .patch({ maxHours: 12, dayLastStartHour: 22 })
      .expect(200);
    expect(response.body).toEqual({
      maxHours: 12,
      bookableDays: 3,
      dayLastStartHour: 22,
    });
    await as('QL').patch({ bookableDays: 7 }).expect(200);
    expect((await as('LT').get().expect(200)).body).toEqual({
      maxHours: 12,
      bookableDays: 7,
      dayLastStartHour: 22,
    });
    expect((await as('CHUB').get().expect(200)).body).toEqual(DEFAULTS);

    // Gửi lại y hệt: không đổi gì thì không ghi nhật ký.
    await as('QL').patch({ bookableDays: 7 }).expect(200);
    expect(await auditOf(hotelA)).toEqual([
      {
        action: 'hotel.booking_rules_updated',
        actor_id: ids.CHU,
        target_id: hotelA,
        details: {
          maxHoursFrom: 8,
          maxHoursTo: 12,
          dayLastStartHourFrom: 27,
          dayLastStartHourTo: 22,
        },
      },
      {
        action: 'hotel.booking_rules_updated',
        actor_id: ids.QL,
        target_id: hotelA,
        details: { bookableDaysFrom: 3, bookableDaysTo: 7 },
      },
    ]);
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('lễ tân và kế toán không sửa được', async () => {
    for (const who of ['LT', 'KT']) {
      await as(who).patch({ maxHours: 4 }).expect(403);
    }
    await http()
      .patch('/hotel/booking-rules')
      .send({ maxHours: 4 })
      .expect(401);
  });

  it('giá trị ngoài khoảng app hiểu được thì 400, không đổi gì', async () => {
    const before = (await as('CHU').get()).body as object;
    for (const body of [
      {},
      { maxHours: 0 },
      { maxHours: 25 },
      { maxHours: 2.5 },
      { maxHours: '4' },
      { bookableDays: 0 },
      { bookableDays: 31 },
      { dayLastStartHour: 13 },
      { dayLastStartHour: 36 },
      { maxHours: 4, hotelId: hotelB },
    ]) {
      await as('CHU').patch(body).expect(400);
    }
    expect((await as('CHU').get()).body).toEqual(before);
  });

  it('giá trị biên hợp lệ', async () => {
    await as('CHU')
      .patch({ maxHours: 1, bookableDays: 1, dayLastStartHour: 14 })
      .expect(200);
    const response = await as('CHU')
      .patch({ maxHours: 24, bookableDays: 30, dayLastStartHour: 35 })
      .expect(200);
    expect(response.body).toEqual({
      maxHours: 24,
      bookableDays: 30,
      dayLastStartHour: 35,
    });
  });
});
