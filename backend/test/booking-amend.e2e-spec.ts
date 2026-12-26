// Sửa lượt ở đã chốt (POST /booking-rooms/:id/amend), mục 11 docs/nghiep-vu-khach-san.md.
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { StayState } from '../src/booking/front-desk.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

interface Hotel {
  id: string;
  staff: Record<string, string>;
  tokens: Record<string, string>;
  types: Record<string, string>;
  rooms: Record<string, string>;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;

const inMinutes = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();

const post = (token: string, path: string, body?: object) => {
  const call = request(app.getHttpServer())
    .post(path)
    .set('Authorization', `Bearer ${token}`);
  return body ? call.send(body) : call;
};
const act = (hotel: Hotel, stayId: string, action: string, body?: object) =>
  post(hotel.tokens.LT, `/booking-rooms/${stayId}/${action}`, body);

async function hold(
  hotel: Hotel,
  from: number,
  to: number,
  { type = 'STANDARD', channel = 'zalo', rooms = 1 } = {},
) {
  const response = await post(hotel.tokens.LT, '/bookings', {
    channelCode: channel,
    guestNickname: NICKNAME,
    rooms: Array.from({ length: rooms }, () => ({
      roomTypeId: hotel.types[type],
      stayType: 'hour',
      startsAt: inMinutes(from),
      endsAt: inMinutes(to),
    })),
  }).expect(201);
  return (response.body as { bookingId: string }).bookingId;
}

/** Booking đã xác nhận, chưa xếp phòng. Phút tính từ bây giờ. */
async function booked(
  hotel: Hotel,
  from: number,
  to: number,
  options: { type?: string; rooms?: number } = {},
) {
  const bookingId = await hold(hotel, from, to, options);
  await post(hotel.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
  const { rows } = await pool.query<{ id: string }>(
    'SELECT id FROM booking_rooms WHERE booking_id = $1',
    [bookingId],
  );
  return { bookingId, stayId: rows[0].id, stayIds: rows.map((r) => r.id) };
}

async function checkedIn(
  hotel: Hotel,
  roomCode: string,
  from = -30,
  to = 90,
  type = 'STANDARD',
) {
  const stay = await booked(hotel, from, to, { type });
  await act(hotel, stay.stayId, 'check-in', {
    roomId: hotel.rooms[roomCode],
  }).expect(200);
  return stay;
}

const stayRow = async (stayId: string) =>
  (
    await pool.query<{ status: string; startsAt: Date; endsAt: Date }>(
      `SELECT status, starts_at AS "startsAt", ends_at AS "endsAt"
       FROM booking_rooms WHERE id = $1`,
      [stayId],
    )
  ).rows[0];

async function auditLog() {
  const { rows } = await pool.query<{
    hotel_id: string;
    actor_id: string;
    action: string;
    target_id: string;
    details: Record<string, unknown>;
  }>(
    `SELECT hotel_id, actor_id, action, target_id, details
     FROM audit_log WHERE action LIKE 'booking.%' ORDER BY id`,
  );
  return rows;
}
/** Số đếm tồn phòng phải khớp với tính lại từ đầu. */
async function expectInventoryExact() {
  const { rows } = await pool.query(
    `WITH real AS (
       SELECT COALESCE(r.room_type_id, br.room_type_id) AS t, b AS block,
         count(DISTINCT COALESCE(br.room_id, br.id)) AS n
       FROM booking_rooms br LEFT JOIN rooms r ON r.id = br.room_id,
         blocks_of(br.occupied) AS b
       WHERE br.status IN ('reserved', 'checked_in', 'checked_out')
       GROUP BY 1, 2
     )
     SELECT * FROM real FULL JOIN room_availability a
       ON a.room_type_id = real.t AND a.block_start = real.block
     WHERE COALESCE(real.n, 0) <> COALESCE(a.booked + a.held, 0)`,
  );
  expect(rows).toEqual([]);
}

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string; code: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('KT', 'accountant')
     ) AS t (c, r) RETURNING id, code`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string; code: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard'), ($1, 'DELUXE', 'Deluxe') RETURNING id, code`,
    [id],
  );
  const typeIds = Object.fromEntries(types.rows.map((r) => [r.code, r.id]));
  const rooms = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id, code`,
    [id, typeIds.STANDARD, typeIds.DELUXE],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['CHU', 'QL', 'LT', 'KT']) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: code, staffCode, password: PASSWORD })
      .expect(200);
    tokens[staffCode] = (response.body as { token: string }).token;
  }
  return {
    id,
    staff: Object.fromEntries(staff.rows.map((r) => [r.code, r.id])),
    tokens,
    types: typeIds,
    rooms: Object.fromEntries(rooms.rows.map((r) => [r.code, r.id])),
  };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  const hasher = new PasswordHasher({ logN: 10 });
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  const passwordHash = await hasher.hash(PASSWORD);
  a = await addHotel('KSA', passwordHash);
  b = await addHotel('KSB', passwordHash);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

afterEach(async () => {
  vi.restoreAllMocks();
  await expectInventoryExact();
});

const amend = (token: string, stayId: string, body: object) =>
  post(token, `/booking-rooms/${stayId}/amend`, body);

async function checkedOut(hotel: Hotel, roomCode: string) {
  const stay = await checkedIn(hotel, roomCode);
  await act(hotel, stay.stayId, 'check-out').expect(200);
  return stay;
}

async function noShow(hotel: Hotel) {
  const stay = await booked(hotel, -30, 60);
  await act(hotel, stay.stayId, 'no-show').expect(200);
  return stay;
}

const amendRows = async () =>
  (await auditLog()).filter((r) => r.action === 'booking.amended');

describe('phân quyền', () => {
  it('chủ, quản lý, lễ tân sửa được; kế toán bị chặn', async () => {
    const stay = await checkedIn(a, '102');
    await amend(a.tokens.KT, stay.stayId, {
      reason: 'Nhap nham gio',
      endsAt: inMinutes(100),
    }).expect(403);
    let minutes = 100;
    for (const role of ['LT', 'QL', 'CHU']) {
      await amend(a.tokens[role], stay.stayId, {
        reason: 'Nhap nham gio',
        endsAt: inMinutes(minutes),
      }).expect(200);
      minutes += 10;
    }
    expect((await amendRows()).map((r) => r.actor_id)).toEqual([
      a.staff.LT,
      a.staff.QL,
      a.staff.CHU,
    ]);
  });

  it('lượt của khách sạn khác trả 404, không đổi gì', async () => {
    const stay = await checkedIn(b, '102');
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.CHU, stay.stayId, {
      reason: 'Thu',
      endsAt: inMinutes(120),
    }).expect(404);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('chưa đăng nhập trả 401', async () => {
    await request(app.getHttpServer())
      .post(`/booking-rooms/${UNKNOWN}/amend`)
      .send({ reason: 'x', endsAt: inMinutes(60) })
      .expect(401);
  });
});

describe('bắt buộc lý do', () => {
  it('thiếu, rỗng hoặc chỉ có khoảng trắng thì 400, không đổi gì', async () => {
    const stay = await checkedIn(a, '102');
    const before = await stayRow(stay.stayId);
    for (const reason of [undefined, '', '   ']) {
      await amend(a.tokens.LT, stay.stayId, {
        reason,
        endsAt: inMinutes(120),
      }).expect(400);
    }
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('không gửi giờ nào, gửi trường lạ hoặc giờ không có múi giờ thì 400', async () => {
    const stay = await checkedIn(a, '102');
    await amend(a.tokens.LT, stay.stayId, { reason: 'x' }).expect(400);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      roomId: a.rooms['202'],
    }).expect(400);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: '2027-01-10T14:00:00',
    }).expect(400);
  });
});

describe('sửa giờ lượt đã chốt', () => {
  it('đã trả phòng: sửa giờ, nhật ký có lý do và giá trị cũ, mới', async () => {
    const stay = await checkedOut(a, '102');
    const before = await stayRow(stay.stayId);
    const startsAt = inMinutes(-40);
    const endsAt = inMinutes(70);
    const response = await amend(a.tokens.LT, stay.stayId, {
      reason: '  Le tan nhap nham gio  ',
      startsAt,
      endsAt,
    }).expect(200);
    const body = response.body as StayState;
    expect(body.status).toBe('checked_out');
    expect(new Date(body.startsAt).toISOString()).toBe(startsAt);
    expect(new Date(body.endsAt).toISOString()).toBe(endsAt);
    const rows = await amendRows();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      hotel_id: a.id,
      actor_id: a.staff.LT,
      target_id: stay.bookingId,
      details: {
        bookingRoomId: stay.stayId,
        status: 'checked_out',
        reason: 'Le tan nhap nham gio',
        fromStartsAt: before.startsAt.toISOString(),
        toStartsAt: startsAt,
        fromEndsAt: before.endsAt.toISOString(),
        toEndsAt: endsAt,
      },
    });
  });

  it('không đến: sửa được, tồn phòng vẫn khớp', async () => {
    const stay = await noShow(a);
    await amend(a.tokens.QL, stay.stayId, {
      reason: 'Sai khung gio',
      startsAt: inMinutes(-60),
      endsAt: inMinutes(30),
    }).expect(200);
    expect((await stayRow(stay.stayId)).status).toBe('no_show');
    expect(await amendRows()).toHaveLength(1);
  });

  it('đang ở: dời giờ ra, tồn phòng được tính lại', async () => {
    const stay = await checkedIn(a, '102');
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'Khach dat 3 tieng',
      endsAt: inMinutes(150),
    }).expect(200);
    // afterEach so tồn phòng với tính lại từ đầu.
  });

  it('đang ở: giờ ra về quá khứ thì 400, phòng không bị nhả', async () => {
    const stay = await checkedIn(a, '102');
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: inMinutes(-5),
    }).expect(400);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
    // Phòng vẫn bận: lượt mới xếp vào phòng 102 ngay bây giờ bị chặn.
    const next = await booked(a, 0, 60);
    await act(a, next.stayId, 'assign', { roomId: a.rooms['102'] }).expect(409);
  });

  it('đang ở từ lâu: giờ ra sau lúc nhận phòng nhưng đã qua thì 400, phòng không bị nhả', async () => {
    const stay = await checkedIn(a, '102', -60, 90);
    await pool.query(
      `UPDATE booking_rooms SET checked_in_at = now() - interval '50 minutes'
       WHERE id = $1`,
      [stay.stayId],
    );
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: inMinutes(-5),
    }).expect(400);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('đang ở quá giờ: chỉ sửa giờ vào thì vẫn được, giờ ra giữ nguyên', async () => {
    const stay = await checkedIn(a, '102', -60, 90);
    await pool.query(
      `UPDATE booking_rooms SET starts_at = now() - interval '3 hours',
         checked_in_at = now() - interval '3 hours', ends_at = now() - interval '1 hour'
       WHERE id = $1`,
      [stay.stayId],
    );
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'Sai gio vao',
      startsAt: inMinutes(-170),
    }).expect(200);
    expect((await stayRow(stay.stayId)).endsAt).toEqual(before.endsAt);
  });

  it('gửi lại đúng giờ đang có thì 200 và không ghi nhật ký', async () => {
    const stay = await checkedIn(a, '102');
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: before.endsAt.toISOString(),
    }).expect(200);
    expect(await amendRows()).toEqual([]);
  });

  it('lượt chưa chốt thì 409, phải dùng thao tác thường', async () => {
    const stay = await booked(a, 30, 90);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: inMinutes(120),
    }).expect(409);
    expect(await amendRows()).toEqual([]);
  });

  it('giờ ra trước giờ vào hoặc trước giờ nhận phòng thật thì 400', async () => {
    const stay = await checkedIn(a, '102');
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      startsAt: inMinutes(60),
      endsAt: inMinutes(30),
    }).expect(400);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      startsAt: inMinutes(-120),
      endsAt: inMinutes(-60),
    }).expect(400);
    expect(await amendRows()).toEqual([]);
  });
});

describe('giữ tồn phòng đúng', () => {
  it('dời giờ ra đè lên lượt sau cùng phòng thì 409, không đổi gì', async () => {
    const stay = await checkedIn(a, '102');
    const next = await booked(a, 120, 180);
    await act(a, next.stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: inMinutes(150),
    }).expect(409);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('dời giờ ra làm hạng hết phòng thì 409, không đổi gì', async () => {
    // Deluxe chỉ có một phòng. Lượt sau đã bán theo hạng, chưa xếp phòng.
    const stay = await checkedIn(a, '101', -30, 20, 'DELUXE');
    await booked(a, 60, 120, { type: 'DELUXE' });
    const before = await stayRow(stay.stayId);
    await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt: inMinutes(100),
    }).expect(409);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });
});

describe('trần độ dài lượt (366 ngày) tính trên giờ cuối cùng', () => {
  const DAY_MINUTES = 24 * 60;
  const TOO_LONG = 'Khoảng thời gian quá dài, hãy kiểm tra lại ngày';

  it('chỉ gửi giờ ra, ghép với giờ vào đang lưu thành quá dài thì 400', async () => {
    const stay = await checkedOut(a, '102');
    const before = await stayRow(stay.stayId);
    const endsAt = new Date(
      before.startsAt.getTime() + (366 * DAY_MINUTES + 1) * 60_000,
    ).toISOString();
    const response = await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt,
    }).expect(400);
    expect((response.body as { message: string }).message).toBe(TOO_LONG);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('chỉ gửi giờ vào, ghép với giờ ra đang lưu thành quá dài thì 400', async () => {
    const stay = await noShow(a);
    const before = await stayRow(stay.stayId);
    const startsAt = new Date(
      before.endsAt.getTime() - (366 * DAY_MINUTES + 1) * 60_000,
    ).toISOString();
    const response = await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      startsAt,
    }).expect(400);
    expect((response.body as { message: string }).message).toBe(TOO_LONG);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('đang ở, phòng có lượt sau: quá dài báo 400 chứ không phải trùng phòng', async () => {
    const stay = await checkedIn(a, '102');
    const next = await booked(a, 120, 180);
    await act(a, next.stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    const before = await stayRow(stay.stayId);
    const endsAt = new Date(
      before.startsAt.getTime() + (366 * DAY_MINUTES + 1) * 60_000,
    ).toISOString();
    const response = await amend(a.tokens.LT, stay.stayId, {
      reason: 'x',
      endsAt,
    }).expect(400);
    expect((response.body as { message: string }).message).toBe(TOO_LONG);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await amendRows()).toEqual([]);
  });

  it('đúng 366 ngày sau khi ghép thì vẫn sửa được', async () => {
    const stay = await checkedOut(a, '102');
    const before = await stayRow(stay.stayId);
    const startsAt = new Date(
      before.endsAt.getTime() - 366 * DAY_MINUTES * 60_000,
    ).toISOString();
    await amend(a.tokens.LT, stay.stayId, { reason: 'x', startsAt }).expect(
      200,
    );
    expect((await stayRow(stay.stayId)).startsAt.toISOString()).toBe(startsAt);
  });
});
