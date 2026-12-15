import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const FULL_NAME = 'nguyen van a';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};
/** Đơn từ app Khách (kênh direct) và đơn kênh Zalo, cùng họ tên, có/không biệt danh. */
const bookings: Partial<Record<'app' | 'zalo', string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const hotelPrivacy = (who: string) => ({
  get: () => http().get('/hotel/guest-privacy').set(auth(who)),
  patch: (body: object) =>
    http().patch('/hotel/guest-privacy').set(auth(who)).send(body),
});
const appPrivacy = (who: string) => ({
  get: () => http().get('/platform/guest-privacy').set(auth(who)),
  patch: (body: object) =>
    http().patch('/platform/guest-privacy').set(auth(who)).send(body),
});
const hotelAudit = async (hotelId: string) =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, details FROM audit_log
       WHERE hotel_id = $1 AND action = 'hotel.guest_anonymous_updated' ORDER BY id`,
      [hotelId],
    )
  ).rows;
const platformAudit = async () =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, details FROM platform_audit_log
       WHERE action = 'guest_app.anonymous_updated' ORDER BY id`,
    )
  ).rows;

interface GuestView {
  bookingId: string;
  guestNickname: string | null;
  guestFullName: string | null;
  guestAnonymous: boolean;
}
const pick = ({ guestNickname, guestFullName, guestAnonymous }: GuestView) => ({
  guestNickname,
  guestFullName,
  guestAnonymous,
});

/** Thông tin khách quầy thấy ở cả ba chỗ: danh sách, chi tiết, sơ đồ phòng. */
async function seen(kind: 'app' | 'zalo') {
  const id = bookings[kind];
  const list = (
    await http()
      .get('/bookings')
      .query({
        from: new Date().toISOString(),
        to: new Date(Date.now() + 3 * 86_400_000).toISOString(),
      })
      .set(auth('LT'))
      .expect(200)
  ).body as GuestView[];
  const detail = (
    await http().get(`/bookings/${id}`).set(auth('LT')).expect(200)
  ).body as GuestView;
  const rooms = (await http().get('/rooms').set(auth('LT')).expect(200))
    .body as { next: GuestView | null }[];
  const inList = list.find((b) => b.bookingId === id);
  const inRooms = rooms.find((r) => r.next?.bookingId === id)?.next;
  if (!inList || !inRooms) throw new Error('Thiếu đơn trong danh sách');
  // Ba chỗ phải giống nhau.
  expect(pick(inList)).toEqual(pick(detail));
  expect(pick(inRooms)).toEqual(pick(detail));
  return pick(detail);
}

async function setFlags(hotelAnonymous: boolean, appAnonymous: boolean) {
  await hotelPrivacy('CHU').patch({ anonymous: hotelAnonymous }).expect(200);
  await appPrivacy('QTHT').patch({ anonymous: appAnonymous }).expect(200);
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

  const admin = await app
    .get(PlatformAdminService)
    .grant({ code: 'QTHT', displayName: 'Quản trị' });
  tokens.QTHT = admin.token;
  ids.QTHT = (
    await pool.query<{ id: string }>(
      `SELECT id FROM platform_admins WHERE code = 'QTHT'`,
    )
  ).rows[0].id;

  // Hai phòng, mỗi phòng một đơn đặt trước cho ngày mai.
  const { rows: type } = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [hotelA],
  );
  for (const [kind, channel, nickname, room] of [
    ['app', 'direct', 'Bin', '101'],
    ['zalo', 'zalo', null, '102'],
  ] as const) {
    const { rows: roomRow } = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
      [hotelA, type[0].id, room],
    );
    const { rows: booking } = await pool.query<{ id: string }>(
      `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, guest_full_name, status)
       VALUES ($1, $2, $3, $4, 'confirmed') RETURNING id`,
      [hotelA, channel, nickname, FULL_NAME],
    );
    bookings[kind] = booking[0].id;
    await pool.query(
      `INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, $4, 'hour',
         date_trunc('hour', now()) + interval '1 day',
         date_trunc('hour', now()) + interval '1 day 2 hours')`,
      [hotelA, booking[0].id, type[0].id, roomRow[0].id],
    );
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('mặc định', () => {
  it('cả hai nút đều bật ẩn danh', async () => {
    expect((await hotelPrivacy('LT').get().expect(200)).body).toEqual({
      anonymous: true,
      guestAppAnonymous: true,
    });
    expect((await appPrivacy('QTHT').get().expect(200)).body).toEqual({
      anonymous: true,
    });
    expect(await seen('app')).toEqual({
      guestNickname: 'Bin',
      guestFullName: null,
      guestAnonymous: true,
    });
    expect(await seen('zalo')).toEqual({
      guestNickname: null,
      guestFullName: null,
      guestAnonymous: true,
    });
  });
});

describe('bốn tổ hợp hai nút (phương án A)', () => {
  // khách sạn ẩn, app Khách ẩn, đơn app thấy đủ, đơn Zalo thấy đủ
  it.each([
    [true, true, false, false],
    [true, false, false, false],
    [false, true, false, true],
    [false, false, true, true],
  ])(
    'khách sạn ẩn=%s, app Khách ẩn=%s',
    async (hotelAnonymous, appAnonymous, appVisible, zaloVisible) => {
      await setFlags(hotelAnonymous, appAnonymous);
      expect((await hotelPrivacy('LT').get().expect(200)).body).toEqual({
        anonymous: hotelAnonymous,
        guestAppAnonymous: appAnonymous,
      });
      expect(await seen('app')).toEqual({
        guestNickname: 'Bin',
        guestFullName: appVisible ? FULL_NAME : null,
        guestAnonymous: !appVisible,
      });
      expect(await seen('zalo')).toEqual({
        guestNickname: null,
        guestFullName: zaloVisible ? FULL_NAME : null,
        guestAnonymous: !zaloVisible,
      });
    },
  );
});

describe('nút của khách sạn', () => {
  beforeAll(() => setFlags(true, true));

  it('chủ và quản lý đổi được, ghi nhật ký giá trị cũ và mới', async () => {
    const before = (await hotelAudit(hotelA)).length;
    await hotelPrivacy('QL').patch({ anonymous: false }).expect(200);
    await hotelPrivacy('CHU').patch({ anonymous: true }).expect(200);
    expect((await hotelAudit(hotelA)).slice(before)).toEqual([
      {
        action: 'hotel.guest_anonymous_updated',
        actor_id: ids.QL,
        details: { anonymousFrom: true, anonymousTo: false },
      },
      {
        action: 'hotel.guest_anonymous_updated',
        actor_id: ids.CHU,
        details: { anonymousFrom: false, anonymousTo: true },
      },
    ]);
  });

  it('không đổi gì thì không ghi nhật ký', async () => {
    const before = await hotelAudit(hotelA);
    const response = await hotelPrivacy('CHU')
      .patch({ anonymous: true })
      .expect(200);
    expect(response.body).toEqual({ anonymous: true, guestAppAnonymous: true });
    expect(await hotelAudit(hotelA)).toEqual(before);
  });

  it('lễ tân và kế toán chỉ xem, không đổi được', async () => {
    for (const who of ['LT', 'KT']) {
      await hotelPrivacy(who).get().expect(200);
      await hotelPrivacy(who).patch({ anonymous: false }).expect(403);
    }
    expect((await hotelPrivacy('CHU').get()).body).toMatchObject({
      anonymous: true,
    });
  });

  it('chỉ đổi khách sạn của mình', async () => {
    await hotelPrivacy('CHUB').patch({ anonymous: false }).expect(200);
    expect((await hotelPrivacy('CHU').get()).body).toMatchObject({
      anonymous: true,
    });
    expect((await hotelPrivacy('CHUB').get()).body).toMatchObject({
      anonymous: false,
    });
    expect(await hotelAudit(hotelB)).toHaveLength(1);
  });

  it('dữ liệu sai thì 400', async () => {
    for (const body of [
      {},
      { anonymous: 'false' },
      { anonymous: true, x: 1 },
    ]) {
      await hotelPrivacy('CHU').patch(body).expect(400);
    }
  });

  it('chưa đăng nhập thì 401; token quản trị hệ thống không dùng được', async () => {
    await http().get('/hotel/guest-privacy').expect(401);
    await http()
      .patch('/hotel/guest-privacy')
      .send({ anonymous: false })
      .expect(401);
    await hotelPrivacy('QTHT').patch({ anonymous: false }).expect(401);
  });
});

describe('nút của quản trị app Khách', () => {
  beforeAll(() => setFlags(true, true));

  it('quản trị hệ thống đổi được, ghi nhật ký hệ thống', async () => {
    const before = (await platformAudit()).length;
    await appPrivacy('QTHT').patch({ anonymous: false }).expect(200);
    await appPrivacy('QTHT').patch({ anonymous: false }).expect(200);
    await appPrivacy('QTHT').patch({ anonymous: true }).expect(200);
    expect((await platformAudit()).slice(before)).toEqual([
      {
        action: 'guest_app.anonymous_updated',
        actor_id: ids.QTHT,
        details: { anonymousFrom: true, anonymousTo: false },
      },
      {
        action: 'guest_app.anonymous_updated',
        actor_id: ids.QTHT,
        details: { anonymousFrom: false, anonymousTo: true },
      },
    ]);
  });

  it('nhân viên khách sạn, kể cả chủ, không dùng được (401)', async () => {
    const before = await platformAudit();
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      await appPrivacy(who).get().expect(401);
      await appPrivacy(who).patch({ anonymous: false }).expect(401);
    }
    await http()
      .patch('/platform/guest-privacy')
      .send({ anonymous: false })
      .expect(401);
    expect(await platformAudit()).toEqual(before);
    expect((await appPrivacy('QTHT').get()).body).toEqual({ anonymous: true });
  });

  it('dữ liệu sai thì 400', async () => {
    await appPrivacy('QTHT').patch({ anonymous: 0 }).expect(400);
  });
});
