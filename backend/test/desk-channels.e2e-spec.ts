import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const DATE = futureDate();

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let roomTypeId: string;
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });

interface DeskChannel {
  code: string;
  name: string;
  hasExternalCode: boolean;
  isMessaging: boolean;
  nonRefundableAllowed: boolean;
}
const deskChannels = async (who = 'LT') =>
  (await http().get('/channels').set(auth(who)).expect(200))
    .body as DeskChannel[];

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const hotelId = (
    await pool.query<{ id: string }>(
      `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
    )
  ).rows[0].id;
  roomTypeId = (
    await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
      [hotelId],
    )
  ).rows[0].id;
  await pool.query(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '101')`,
    [hotelId, roomTypeId],
  );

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

  const passwordHash = await hasher.hash(PASSWORD);
  for (const [code, role] of [
    ['CHU', 'owner'],
    ['QL', 'manager'],
    ['LT', 'receptionist'],
    ['KT', 'accountant'],
  ]) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, passwordHash],
    );
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode: 'KSA', staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
  tokens.QTHT = (
    await app
      .get(PlatformAdminService)
      .grant({ code: 'QTHT', displayName: 'Quản trị' })
  ).token;
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('GET /channels cho quầy lễ tân', () => {
  it('kênh đang bật theo tên, chỉ mã, tên, có mã đơn; không cache', async () => {
    const response = await http().get('/channels').set(auth('LT')).expect(200);
    expect(response.headers['cache-control']).toBe('no-store');
    const list = response.body as DeskChannel[];
    const { rows } = await pool.query<DeskChannel>(
      `SELECT code, name, has_external_code AS "hasExternalCode",
         code IN ('zalo', 'facebook') AS "isMessaging",
         code NOT IN ('direct', 'walk_in') AS "nonRefundableAllowed" FROM channels
       ORDER BY lower(name), code`,
    );
    expect(list).toEqual(rows);
    expect(list.find((c) => c.code === 'g2j')).toEqual({
      code: 'g2j',
      name: 'G2J',
      hasExternalCode: true,
      isMessaging: false,
      nonRefundableAllowed: true,
    });
  });

  it('chủ, quản lý, lễ tân xem được; kế toán 403; không token hoặc token quản trị hệ thống 401', async () => {
    for (const who of ['CHU', 'QL', 'LT']) await deskChannels(who);
    await http().get('/channels').set(auth('KT')).expect(403);
    await http().get('/channels').expect(401);
    await http().get('/channels').set(auth('QTHT')).expect(401);
  });

  it('kênh mới thêm hiện ngay; kênh tắt bị ẩn nhưng đơn cũ vẫn mang đúng tên kênh', async () => {
    await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'kynp', name: 'KYNP' })
      .expect(201);
    expect(await deskChannels()).toContainEqual({
      code: 'kynp',
      name: 'KYNP',
      hasExternalCode: false,
      isMessaging: false,
      nonRefundableAllowed: true,
    });

    const held = await http()
      .post('/bookings')
      .set(auth('LT'))
      .send({
        channelCode: 'g2j',
        rooms: [
          {
            roomTypeId,
            stayType: 'hour',
            startsAt: `${DATE}T14:00:00+07:00`,
            endsAt: `${DATE}T16:00:00+07:00`,
          },
        ],
      })
      .expect(201);
    const bookingId = (held.body as { bookingId: string }).bookingId;

    await http()
      .patch('/platform/channels/g2j')
      .set(auth('QTHT'))
      .send({ isActive: false })
      .expect(200);
    const codes = (await deskChannels()).map((c) => c.code);
    expect(codes).not.toContain('g2j');
    expect(codes).toContain('kynp');

    const booking = await http()
      .get(`/bookings/${bookingId}`)
      .set(auth('LT'))
      .expect(200);
    expect(booking.body).toMatchObject({
      channelCode: 'g2j',
      channelName: 'G2J',
    });
    // Đơn cũ của kênh đã tắt vẫn xác nhận được, kèm mã đơn của kênh.
    await http()
      .post(`/bookings/${bookingId}/confirm`)
      .set(auth('LT'))
      .send({ externalCode: 'G2J-1' })
      .expect(200);

    await http()
      .patch('/platform/channels/g2j')
      .set(auth('QTHT'))
      .send({ isActive: true })
      .expect(200);
    expect((await deskChannels()).map((c) => c.code)).toContain('g2j');
  });
});
