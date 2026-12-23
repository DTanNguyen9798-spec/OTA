// Tra khách cũ ở quầy (mục 2 bước 1, quyền mục 11, ẩn danh mục 5 docs/nghiep-vu-khach-san.md).
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const PROFILE = {
  fullName: 'Nguyễn Văn Khách',
  documentType: 'cccd',
  documentNumber: '079090001234',
  phone: '0901.234.567',
};
/** Không được lọt vào phản hồi (khi ẩn danh) và nhật ký. */
const SECRETS = ['Khách', '079090001234', '901234567', '234.567'];

interface Hotel {
  id: string;
  tokens: Record<string, string>;
  rooms: Record<string, string>;
  type: string;
}
interface Hit {
  bookingId: string;
  bookingCode: string;
  guestNickname: string | null;
  guestFullName: string | null;
  guestAnonymous: boolean;
  roomCode: string | null;
  matchedBy: string[];
  stayGuestIds: string[];
}
interface Result {
  results: Hit[];
  truncated: boolean;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;

const inMinutes = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();

const call = (
  token: string,
  method: 'get' | 'post',
  path: string,
  body?: object,
) => {
  const req = request(app.getHttpServer())
    [method](path)
    .set('Authorization', `Bearer ${token}`);
  return body ? req.send(body) : req;
};

const lookup = (token: string, query: unknown) =>
  call(token, 'post', '/guest-lookup', { query });

/** Đơn Zalo (hoặc `channelCode`), nhận phòng 102, nhập hồ sơ, rồi trả phòng (`checkOut`): khách cũ. */
async function pastGuest(hotel: Hotel, channelCode = 'zalo', checkOut = true) {
  const held = await call(hotel.tokens.LT, 'post', '/bookings', {
    channelCode,
    guestNickname: 'Gau Truc',
    rooms: [
      {
        roomTypeId: hotel.type,
        stayType: 'hour',
        startsAt: inMinutes(-30),
        endsAt: inMinutes(90),
      },
    ],
  }).expect(201);
  const { bookingId } = held.body as { bookingId: string };
  await call(hotel.tokens.LT, 'post', `/bookings/${bookingId}/confirm`).expect(
    200,
  );
  const { rows } = await pool.query<{ id: string; code: string }>(
    `SELECT br.id, b.code FROM booking_rooms br JOIN bookings b ON b.id = br.booking_id
     WHERE br.booking_id = $1`,
    [bookingId],
  );
  const stayId = rows[0].id;
  await call(hotel.tokens.LT, 'post', `/booking-rooms/${stayId}/check-in`, {
    roomId: hotel.rooms['102'],
  }).expect(200);
  const guest = await call(
    hotel.tokens.LT,
    'post',
    `/booking-rooms/${stayId}/guests`,
    PROFILE,
  ).expect(201);
  if (checkOut) {
    await call(
      hotel.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);
  }
  return {
    bookingId,
    bookingCode: rows[0].code,
    guestId: (guest.body as { id: string }).id,
  };
}

/** Đơn Zalo `count` phòng, đã xác nhận; trả mã đơn và các lượt ở (chưa nhận phòng). */
async function confirmedStays(
  hotel: Hotel,
  count: number,
  channelCode = 'zalo',
) {
  const room = {
    roomTypeId: hotel.type,
    stayType: 'hour',
    startsAt: inMinutes(-30),
    endsAt: inMinutes(90),
  };
  const held = await call(hotel.tokens.LT, 'post', '/bookings', {
    channelCode,
    guestNickname: 'Gau Truc',
    rooms: Array.from({ length: count }, () => room),
  }).expect(201);
  const { bookingId } = held.body as { bookingId: string };
  await call(hotel.tokens.LT, 'post', `/bookings/${bookingId}/confirm`).expect(
    200,
  );
  const { rows } = await pool.query<{ id: string; code: string }>(
    `SELECT br.id, b.code FROM booking_rooms br JOIN bookings b ON b.id = br.booking_id
     WHERE br.booking_id = $1 ORDER BY br.id`,
    [bookingId],
  );
  return {
    bookingId,
    bookingCode: rows[0].code,
    stayIds: rows.map((r) => r.id),
  };
}

/** Nhận phòng `roomCode` cho lượt ở và nhập một hồ sơ; trả id hồ sơ. */
async function checkInWithGuest(
  hotel: Hotel,
  stayId: string,
  roomCode: string,
  profile: typeof PROFILE,
) {
  await call(hotel.tokens.LT, 'post', `/booking-rooms/${stayId}/check-in`, {
    roomId: hotel.rooms[roomCode],
  }).expect(200);
  const guest = await call(
    hotel.tokens.LT,
    'post',
    `/booking-rooms/${stayId}/guests`,
    profile,
  ).expect(201);
  return (guest.body as { id: string }).id;
}

const lookupAudit = async () =>
  (
    await pool.query<{ actor_id: string; details: object }>(
      `SELECT actor_id, details FROM audit_log
       WHERE action = 'guest_lookup.searched' ORDER BY id`,
    )
  ).rows;

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('KT', 'accountant')
     ) AS t (c, r)`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [id],
  );
  const type = types.rows[0].id;
  const rooms = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202') RETURNING id, code`,
    [id, type],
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
    tokens,
    type,
    rooms: Object.fromEntries(rooms.rows.map((r) => [r.code, r.id])),
  };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(new PasswordHasher({ logN: 10 }))
      // Giới hạn 30 lần tra/phút theo IP: cả file tra quá số đó trong một phút.
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  const passwordHash = await new PasswordHasher({ logN: 10 }).hash(PASSWORD);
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
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;
    UPDATE hotels SET guest_anonymous = true;
    UPDATE platform_settings SET guest_app_anonymous = true;`);
});

describe('tra khach cu', () => {
  it('an danh bat, khach cu: giay to, dien thoai khong ra gi; chi con biet danh', async () => {
    const past = await pastGuest(a);
    for (const query of ['079090001234', '0901234567']) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
    const response = await lookup(a.tokens.CHU, 'Gau Truc').expect(200);
    expect((response.body as Result).results).toEqual([
      expect.objectContaining({
        bookingId: past.bookingId,
        guestFullName: null,
        matchedBy: ['nickname'],
        stayGuestIds: [],
      }),
    ]);
  });

  it('an danh tat, khach cu: khop giay to, dien thoai, tra id ho so', async () => {
    const past = await pastGuest(a);
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [a.id],
    );
    for (const query of ['079090001234', '0901234567']) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect((response.body as Result).results[0]).toMatchObject({
        bookingId: past.bookingId,
        stayGuestIds: [past.guestId],
      });
    }
  });

  it('an danh bat, khach dang o: khop dung giay to, dien thoai, biet danh; khong co ho ten', async () => {
    const staying = await pastGuest(a, 'zalo', false);
    for (const [query, kind] of [
      ['0790 9000 1234', 'document'],
      ['+84 901 234 567', 'phone'],
      ['  gau   TRUC ', 'nickname'],
    ]) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({
        results: [
          expect.objectContaining({
            bookingId: staying.bookingId,
            bookingCode: staying.bookingCode,
            guestNickname: 'Gau Truc',
            guestFullName: null,
            guestAnonymous: true,
            roomCode: '102',
            matchedBy: [kind],
            // Ẩn danh: không trả id hồ sơ lưu trú, kể cả khách đang ở.
            stayGuestIds: [],
          }),
        ],
        truncated: false,
      });
      for (const secret of SECRETS) {
        expect(JSON.stringify(response.body)).not.toContain(secret);
      }
    }
  });

  it('an danh tat: khop dung giay to, dien thoai, biet danh', async () => {
    const past = await pastGuest(a);
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [a.id],
    );
    for (const [query, kind] of [
      ['0790 9000 1234', 'document'],
      ['+84 901 234 567', 'phone'],
      ['  gau   TRUC ', 'nickname'],
    ]) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({
        results: [
          expect.objectContaining({
            bookingId: past.bookingId,
            bookingCode: past.bookingCode,
            guestNickname: 'Gau Truc',
            // Đơn Zalo không có họ tên trên đơn: lấy từ hồ sơ khớp (biệt danh thì không có).
            guestFullName: kind === 'nickname' ? null : PROFILE.fullName,
            guestAnonymous: false,
            roomCode: '102',
            matchedBy: [kind],
            stayGuestIds: kind === 'nickname' ? [] : [past.guestId],
          }),
        ],
        truncated: false,
      });
    }

    // Mỗi lần tra một dòng nhật ký, không có chuỗi đã gõ.
    const entries = await lookupAudit();
    expect(entries).toHaveLength(3);
    expect(entries[0].details).toEqual({
      kinds: 'document,phone,nickname',
      results: 1,
      truncated: false,
    });
    expect(entries[2].details).toMatchObject({ kinds: 'nickname' });
    for (const secret of [...SECRETS, 'Gau', 'gau']) {
      expect(JSON.stringify(entries)).not.toContain(secret);
    }
  });

  it('dien thoai luu 0084, +84, 0: go kieu nao cung ra, so gan giong thi khong', async () => {
    const { stayIds } = await confirmedStays(a, 2);
    const guestId = await checkInWithGuest(a, stayIds[0], '102', {
      ...PROFILE,
      phone: '0084 901 234 567',
    });
    // Thừa một chữ số: không phải cùng số.
    await checkInWithGuest(a, stayIds[1], '202', {
      ...PROFILE,
      documentNumber: '079090009999',
      phone: '0084 901 234 5678',
    });
    for (const stayId of stayIds) {
      await call(
        a.tokens.LT,
        'post',
        `/booking-rooms/${stayId}/check-out`,
      ).expect(200);
    }
    const queries = ['0901234567', '+84 901 234 567', '0084 901 234 567'];

    // Ẩn danh bật: khách cũ vẫn không khớp điện thoại.
    for (const query of queries) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }

    await pool.query('UPDATE hotels SET guest_anonymous = false');
    for (const stored of [
      '0084 901 234 567',
      '+84 901.234.567',
      '0901234567',
    ]) {
      await pool.query('UPDATE stay_guests SET phone = $2 WHERE id = $1', [
        guestId,
        stored,
      ]);
      for (const query of queries) {
        const response = await lookup(a.tokens.CHU, query).expect(200);
        expect((response.body as Result).results).toEqual([
          expect.objectContaining({
            matchedBy: ['phone'],
            stayGuestIds: [guestId],
          }),
        ]);
        const other = await lookup(b.tokens.CHU, query).expect(200);
        expect(other.body).toEqual({ results: [], truncated: false });
      }
    }
  });

  it('may ban luu 0084, +84, 84, 02x: go kieu nao cung ra, so gan giong thi khong', async () => {
    const { stayIds } = await confirmedStays(a, 2);
    const guestId = await checkInWithGuest(a, stayIds[0], '102', {
      ...PROFILE,
      phone: '+84 28 3822 1234',
    });
    const nearId = await checkInWithGuest(a, stayIds[1], '202', {
      ...PROFILE,
      documentNumber: '079090009999',
      phone: '+84 28 3822 12345',
    });
    await pool.query('UPDATE hotels SET guest_anonymous = false');
    const setPhone = (id: string, phone: string) =>
      pool.query('UPDATE stay_guests SET phone = $2 WHERE id = $1', [
        id,
        phone,
      ]);
    const forms = [
      '028 3822 1234',
      '+84 28 3822 1234',
      '84 28 3822 1234',
      '0084 28 3822 1234',
    ];
    for (const stored of forms) {
      await setPhone(guestId, stored);
      for (const query of forms) {
        const response = await lookup(a.tokens.CHU, query).expect(200);
        expect((response.body as Result).results).toEqual([
          expect.objectContaining({
            matchedBy: ['phone'],
            stayGuestIds: [guestId],
          }),
        ]);
      }
    }

    // 10 chữ số không bắt đầu bằng 2: SQL không đổi đầu, nên gõ dạng 0... không ra.
    await setPhone(nearId, '+84 38 3822 1234');
    const other = await lookup(a.tokens.CHU, '038 3822 1234').expect(200);
    expect(other.body).toEqual({ results: [], truncated: false });
  });

  it('an danh bat: khach da tra chi con khop biet danh, khong co ho ten va ho so', async () => {
    const past = await pastGuest(a);
    for (const query of ['0790 9000 1234', '+84 901 234 567']) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
    const response = await lookup(a.tokens.CHU, '  gau   TRUC ').expect(200);
    expect(response.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId: past.bookingId,
          bookingCode: past.bookingCode,
          guestNickname: 'Gau Truc',
          guestFullName: null,
          guestAnonymous: true,
          roomCode: '102',
          matchedBy: ['nickname'],
          stayGuestIds: [],
        }),
      ],
      truncated: false,
    });
    expect(JSON.stringify(response.body)).not.toContain(past.guestId);
    for (const secret of SECRETS) {
      expect(JSON.stringify(response.body)).not.toContain(secret);
    }
  });

  it('an danh bat, don hai phong: chi khop ho so cua phong dang o', async () => {
    const { bookingId, stayIds } = await confirmedStays(a, 2);
    // Hai hồ sơ chung số điện thoại, khác giấy tờ.
    const leftGuest = await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    const stayingGuest = await checkInWithGuest(a, stayIds[1], '202', {
      ...PROFILE,
      fullName: 'Trần Thị Ở',
      documentNumber: '079090005678',
    });
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayIds[0]}/check-out`,
    ).expect(200);

    // Giấy tờ của phòng đã trả: không ra.
    const left = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect(left.body).toEqual({ results: [], truncated: false });

    // Điện thoại chung: chỉ hồ sơ phòng đang ở.
    for (const [query, kind] of [
      ['0901234567', 'phone'],
      ['079090005678', 'document'],
    ]) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({
        results: [
          expect.objectContaining({
            bookingId,
            guestFullName: null,
            guestAnonymous: true,
            matchedBy: [kind],
            // Ẩn danh: không trả id hồ sơ, kể cả khách đang ở.
            stayGuestIds: [],
          }),
        ],
        truncated: false,
      });
      expect(JSON.stringify(response.body)).not.toContain(leftGuest);
      expect(JSON.stringify(response.body)).not.toContain(stayingGuest);
      for (const secret of [...SECRETS, 'Trần', '079090005678']) {
        expect(JSON.stringify(response.body)).not.toContain(secret);
      }
    }
  });

  it('an danh bat, khach chuyen phong: tra giay to luot cu ra khach dang o', async () => {
    const { bookingId, stayIds } = await confirmedStays(a, 1);
    await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    await call(a.tokens.QL, 'post', `/booking-rooms/${stayIds[0]}/move`, {
      roomId: a.rooms['202'],
    }).expect(200);

    const response = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect(response.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId,
          guestFullName: null,
          guestAnonymous: true,
          roomCode: '202',
          matchedBy: ['document'],
          stayGuestIds: [],
        }),
      ],
      truncated: false,
    });
  });

  it('chuyen phong roi tra phong, an danh bat thi khong khop', async () => {
    const { bookingId, stayIds } = await confirmedStays(a, 1);
    const guestId = await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    await call(a.tokens.QL, 'post', `/booking-rooms/${stayIds[0]}/move`, {
      roomId: a.rooms['202'],
    }).expect(200);
    const moved = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE moved_from_id = $1',
      [stayIds[0]],
    );
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${moved.rows[0].id}/check-out`,
    ).expect(200);

    for (const query of ['079090001234', '0901234567']) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
    // Biệt danh vẫn ra, nhưng không lộ hồ sơ.
    const response = await lookup(a.tokens.CHU, 'Gau Truc').expect(200);
    expect(response.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId,
          guestFullName: null,
          guestAnonymous: true,
          roomCode: '202',
          matchedBy: ['nickname'],
          stayGuestIds: [],
        }),
      ],
      truncated: false,
    });
    expect(JSON.stringify(response.body)).not.toContain(guestId);
    for (const secret of SECRETS) {
      expect(JSON.stringify(response.body)).not.toContain(secret);
    }
  });

  it('chuyen phong roi tra phong, an danh bat: GET /stay-guests/:id luot cu 404', async () => {
    const { stayIds } = await confirmedStays(a, 1);
    const guestId = await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    await call(a.tokens.QL, 'post', `/booking-rooms/${stayIds[0]}/move`, {
      roomId: a.rooms['202'],
    }).expect(200);
    // Còn đang ở (phòng mới): hồ sơ gắn lượt cũ vẫn xem được.
    await call(a.tokens.CHU, 'get', `/stay-guests/${guestId}`).expect(200);
    const moved = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE moved_from_id = $1',
      [stayIds[0]],
    );
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${moved.rows[0].id}/check-out`,
    ).expect(200);

    const viewedBefore = await pool.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM audit_log WHERE action = 'stay_guest.viewed'`,
    );
    for (const who of ['CHU', 'QL', 'LT']) {
      const response = await call(
        a.tokens[who],
        'get',
        `/stay-guests/${guestId}`,
      ).expect(404);
      for (const secret of SECRETS) {
        expect(JSON.stringify(response.body)).not.toContain(secret);
      }
    }
    const viewedAfter = await pool.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM audit_log WHERE action = 'stay_guest.viewed'`,
    );
    expect(viewedAfter.rows[0].n).toBe(viewedBefore.rows[0].n);
  });

  it('don hai phong: ma phong lay theo phong khop dang o, khong theo phong nhan sau cung', async () => {
    const { bookingId, stayIds } = await confirmedStays(a, 2);
    await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    await checkInWithGuest(a, stayIds[1], '202', {
      ...PROFILE,
      fullName: 'Trần Thị Ở',
      documentNumber: '079090005678',
      phone: '0911111111',
    });
    // Phòng 202 nhận sau cùng rồi trả; khách 102 vẫn đang ở.
    await pool.query(
      `UPDATE booking_rooms SET checked_in_at = checked_in_at - interval '5 minutes'
       WHERE id = $1`,
      [stayIds[0]],
    );
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayIds[1]}/check-out`,
    ).expect(200);
    const response = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect(response.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId,
          roomCode: '102',
          matchedBy: ['document'],
        }),
      ],
      truncated: false,
    });
  });

  it('chi khop dung: mot phan so, ten that khong ra ket qua', async () => {
    await pastGuest(a);
    for (const query of ['0790900', '090123456', 'Gau', PROFILE.fullName]) {
      const response = await lookup(a.tokens.QL, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
  });

  it('khach san tat an danh: thay ho ten (don Zalo chi theo nut khach san)', async () => {
    await pastGuest(a);
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [a.id],
    );
    const response = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect((response.body as Result).results[0]).toMatchObject({
      guestFullName: PROFILE.fullName,
      guestAnonymous: false,
    });
  });

  it('nut an danh app Khach bat (khach san tat), don app Khach: chi khop khach dang o', async () => {
    const past = await pastGuest(a, 'direct');
    const { bookingId: stayingId, stayIds } = await confirmedStays(
      a,
      1,
      'direct',
    );
    const stayingGuest = await checkInWithGuest(a, stayIds[0], '202', {
      ...PROFILE,
      fullName: 'Trần Thị Ở',
      documentNumber: '079090005678',
      phone: '0911111111',
    });
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [a.id],
    );

    // Khách đã trả phòng: giấy tờ, điện thoại không khớp.
    for (const query of ['079090001234', '0901234567']) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
    // Khách đang ở vẫn khớp, nhưng ẩn họ tên và id hồ sơ.
    for (const [query, kind] of [
      ['079090005678', 'document'],
      ['0911 111 111', 'phone'],
    ]) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({
        results: [
          expect.objectContaining({
            bookingId: stayingId,
            channelCode: 'direct',
            guestFullName: null,
            guestAnonymous: true,
            roomCode: '202',
            matchedBy: [kind],
            stayGuestIds: [],
          }),
        ],
        truncated: false,
      });
      expect(JSON.stringify(response.body)).not.toContain(stayingGuest);
      expect(JSON.stringify(response.body)).not.toContain('Trần');
    }
    const byNickname = await lookup(a.tokens.CHU, 'Gau Truc').expect(200);
    expect(JSON.stringify(byNickname.body)).not.toContain(past.guestId);
    for (const secret of SECRETS) {
      expect(JSON.stringify(byNickname.body)).not.toContain(secret);
    }

    // Đối chứng: tắt nút app Khách thì khách cũ khớp lại, đủ họ tên và hồ sơ.
    await pool.query(
      'UPDATE platform_settings SET guest_app_anonymous = false',
    );
    const shown = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect(shown.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId: past.bookingId,
          guestFullName: PROFILE.fullName,
          guestAnonymous: false,
          matchedBy: ['document'],
          stayGuestIds: [past.guestId],
        }),
      ],
      truncated: false,
    });
  });

  it('nut an danh app Khach bat khong che don kenh khac', async () => {
    const past = await pastGuest(a);
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [a.id],
    );
    const response = await lookup(a.tokens.CHU, '079090001234').expect(200);
    expect(response.body).toEqual({
      results: [
        expect.objectContaining({
          bookingId: past.bookingId,
          guestFullName: PROFILE.fullName,
          guestAnonymous: false,
          stayGuestIds: [past.guestId],
        }),
      ],
      truncated: false,
    });
  });

  it('du lieu sai thi 400, khong nhac lai gia tri', async () => {
    for (const query of ['x', 'y'.repeat(51), 123]) {
      const response = await lookup(a.tokens.CHU, query).expect(400);
      expect(JSON.stringify(response.body)).not.toContain('yyyyy');
    }
    expect(await lookupAudit()).toEqual([]);
  });
});

describe('phong chua nhan', () => {
  it('don hai phong, ho so nhap o phong chua nhan: khong khop giay to, khong tra phong kia', async () => {
    const { stayIds } = await confirmedStays(a, 2);
    const waiting = {
      ...PROFILE,
      documentNumber: '079000111222',
      phone: '0900111222',
    };
    await checkInWithGuest(a, stayIds[0], '102', PROFILE);
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayIds[1]}/guests`,
      waiting,
    ).expect(201);
    for (const query of [waiting.documentNumber, waiting.phone]) {
      const response = await lookup(a.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
    const other = await lookup(a.tokens.CHU, PROFILE.documentNumber).expect(
      200,
    );
    expect(other.body).toMatchObject({ results: [{ roomCode: '102' }] });
  });

  it('ky tu dieu khien thi 400', async () => {
    await lookup(a.tokens.CHU, 'a\u0000b').expect(400);
  });
});

describe('quyen va pham vi', () => {
  it('le tan, ke toan 403; chua dang nhap 401; khong ghi nhat ky', async () => {
    await pastGuest(a);
    for (const who of ['LT', 'KT']) {
      await lookup(a.tokens[who], '079090001234').expect(403);
    }
    await request(app.getHttpServer())
      .post('/guest-lookup')
      .send({ query: '079090001234' })
      .expect(401);
    expect(await lookupAudit()).toEqual([]);
  });

  it('khach san khac khong thay khach cua minh', async () => {
    await pastGuest(a);
    for (const query of ['079090001234', '0901234567', 'Gau Truc']) {
      const response = await lookup(b.tokens.CHU, query).expect(200);
      expect(response.body).toEqual({ results: [], truncated: false });
    }
  });

  it('khach dang giu cho, chua nhan phong thi khong tinh la khach cu', async () => {
    await call(a.tokens.LT, 'post', '/bookings', {
      channelCode: 'zalo',
      guestNickname: 'Moi Den',
      rooms: [
        {
          roomTypeId: a.type,
          stayType: 'hour',
          startsAt: inMinutes(60),
          endsAt: inMinutes(180),
        },
      ],
    }).expect(201);
    const response = await lookup(a.tokens.CHU, 'Moi Den').expect(200);
    expect(response.body).toEqual({ results: [], truncated: false });
  });
});
