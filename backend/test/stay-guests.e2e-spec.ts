// Hồ sơ khai lưu trú (mục 5, quyền mục 11 docs/nghiep-vu-khach-san.md).
import { randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { FIELD_KEYS_ENV, FieldCrypto } from '../src/crypto/field-crypto.js';
import { stayGuestContext } from '../src/stay/stay-guest.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
// Khoá chỉ sống trong test này.
const KEYS = `1:${randomBytes(32).toString('base64')}`;
const PROFILE = {
  fullName: 'Nguyễn Văn Khách',
  birthDate: '1990-05-17',
  gender: 'male',
  documentType: 'cccd',
  documentNumber: '079090001234',
  nationality: 'vn',
  address: '12 Đường Thử, Quận 1',
  phone: '0901234567',
};
/** Những chuỗi không được lọt ra ngoài bản mã, danh sách và nhật ký. */
const SECRETS = [
  'Khách',
  '079090001234',
  '1990-05-17',
  'Đường Thử',
  '0901234567',
];

interface Hotel {
  id: string;
  tokens: Record<string, string>;
  rooms: Record<string, string>;
  type: string;
}
interface GuestBody {
  id: string;
  bookingRoomId: string;
  missingFields: string[];
  profile?: Record<string, string | null>;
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
  method: 'get' | 'post' | 'put',
  path: string,
  body?: object,
  target = app,
) => {
  const req = request(target.getHttpServer())
    [method](path)
    .set('Authorization', `Bearer ${token}`);
  return body ? req.send(body) : req;
};

async function booked(hotel: Hotel) {
  const held = await call(hotel.tokens.LT, 'post', '/bookings', {
    channelCode: 'zalo',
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
  const { rows } = await pool.query<{ id: string }>(
    'SELECT id FROM booking_rooms WHERE booking_id = $1',
    [bookingId],
  );
  return { bookingId, stayId: rows[0].id };
}

async function checkedIn(hotel: Hotel, room = '102') {
  const stay = await booked(hotel);
  await call(
    hotel.tokens.LT,
    'post',
    `/booking-rooms/${stay.stayId}/check-in`,
    {
      roomId: hotel.rooms[room],
    },
  ).expect(200);
  return stay;
}

const addGuest = (token: string, stayId: string, body: object = PROFILE) =>
  call(token, 'post', `/booking-rooms/${stayId}/guests`, body);

const auditOf = async (id: string) =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, details FROM audit_log
       WHERE target_type = 'stay_guest' AND target_id = $1 ORDER BY id`,
      [id],
    )
  ).rows;

async function createApp(keys: string | undefined) {
  if (keys === undefined) delete process.env[FIELD_KEYS_ENV];
  else process.env[FIELD_KEYS_ENV] = keys;
  const { AppModule } = await import('../src/app.module.js');
  const created = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(new PasswordHasher({ logN: 10 }))
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await created.init();
  return created;
}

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
  app = await createApp(KEYS);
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
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

describe('nhap ho so', () => {
  it('le tan nhap duoc, database chi giu ban ma, nhat ky khong co du lieu khach', async () => {
    const { stayId } = await checkedIn(a);
    const created = await addGuest(a.tokens.LT, stayId).expect(201);
    const body = created.body as GuestBody;
    expect(body).toMatchObject({
      bookingRoomId: stayId,
      missingFields: [],
      profile: { ...PROFILE, nationality: 'VN' },
    });

    const { rows } = await pool.query<{
      profile_encrypted: string;
      missing_fields: string[];
    }>(
      'SELECT profile_encrypted, missing_fields FROM stay_guests WHERE id = $1',
      [body.id],
    );
    expect(rows[0].profile_encrypted).toMatch(/^v1\./);
    for (const secret of SECRETS) {
      expect(rows[0].profile_encrypted).not.toContain(secret);
    }
    const crypto = new FieldCrypto(KEYS);
    expect(
      JSON.parse(
        crypto.decrypt(
          rows[0].profile_encrypted,
          stayGuestContext(a.id, body.id),
        ),
      ),
    ).toMatchObject({ documentNumber: '079090001234' });
    // Chép bản mã sang dòng hay khách sạn khác thì không giải mã được.
    expect(() =>
      crypto.decrypt(
        rows[0].profile_encrypted,
        stayGuestContext(b.id, body.id),
      ),
    ).toThrow();

    const entries = await auditOf(body.id);
    expect(entries.map((e) => e.action)).toEqual(['stay_guest.created']);
    expect(entries[0].details).toEqual({ bookingRoomId: stayId });
  });

  it('nhap thieu truong thi van luu, bao truong con thieu', async () => {
    const { stayId } = await booked(a);
    const created = await addGuest(a.tokens.LT, stayId, {
      fullName: 'Khách Một',
      documentType: 'passport',
      phone: '',
    }).expect(201);
    expect((created.body as GuestBody).missingFields).toEqual([
      'birthDate',
      'gender',
      'documentNumber',
      'nationality',
      'address',
      'phone',
    ]);
  });

  it('du lieu sai thi 400, khong nhac lai gia tri', async () => {
    const { stayId } = await checkedIn(a);
    for (const bad of [
      { birthDate: '2999-01-01' },
      { birthDate: '1990-02-30' },
      { documentNumber: '0790-9000/1234' },
      { gender: 'x' },
      { nationality: 'Viet Nam' },
      { photo: 'abc' },
    ]) {
      const response = await addGuest(a.tokens.LT, stayId, bad).expect(400);
      expect(JSON.stringify(response.body)).not.toContain('9000/1234');
    }
  });

  it('luot da huy thi 409', async () => {
    const { bookingId, stayId } = await booked(a);
    await call(a.tokens.LT, 'post', `/bookings/${bookingId}/cancel`, {}).expect(
      200,
    );
    await addGuest(a.tokens.LT, stayId).expect(409);
  });

  it('sua ho so: ghi ten truong da doi, gui lai y nguyen thi khong ghi', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const changed = { ...PROFILE, address: '34 Đường Khác', phone: null };
    const updated = await call(
      a.tokens.LT,
      'put',
      `/stay-guests/${id}`,
      changed,
    ).expect(200);
    expect(updated.body).toMatchObject({
      missingFields: ['phone'],
      profile: { address: '34 Đường Khác', phone: null },
    });
    await call(a.tokens.LT, 'put', `/stay-guests/${id}`, changed).expect(200);
    const entries = await auditOf(id);
    expect(entries.map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.updated',
    ]);
    expect(entries[1].details).toEqual({ fields: 'address,phone' });
  });
});

describe('xem ho so', () => {
  it('danh sach khong co du lieu khach; moi lan xem day du deu ghi nhat ky', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;

    const list = await call(
      a.tokens.LT,
      'get',
      `/booking-rooms/${stayId}/guests`,
    ).expect(200);
    expect(list.body).toEqual({
      guests: [expect.objectContaining({ id, missingFields: [] })],
      encryptionAvailable: true,
    });
    for (const secret of SECRETS) {
      expect(JSON.stringify(list.body)).not.toContain(secret);
    }

    for (let i = 0; i < 2; i++) {
      const viewed = await call(
        a.tokens.LT,
        'get',
        `/stay-guests/${id}`,
      ).expect(200);
      expect((viewed.body as GuestBody).profile).toMatchObject({
        documentNumber: '079090001234',
      });
    }
    const entries = await auditOf(id);
    expect(entries.map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.viewed',
      'stay_guest.viewed',
    ]);
    expect(entries[1].details).toEqual({ past: false });
    for (const secret of SECRETS) {
      expect(JSON.stringify(entries)).not.toContain(secret);
    }
  });

  it('chuyen phong: ho so di theo khach sang luot moi', async () => {
    const { stayId } = await checkedIn(a, '102');
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const moved = await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/move`,
      {
        roomId: a.rooms['202'],
      },
    ).expect(200);
    const { bookingRoomId } = moved.body as { bookingRoomId: string };
    const list = await call(
      a.tokens.LT,
      'get',
      `/booking-rooms/${bookingRoomId}/guests`,
    ).expect(200);
    expect(
      (list.body as { guests: GuestBody[] }).guests.map((g) => g.id),
    ).toEqual([id]);
    // Lượt cũ đã đóng nhưng khách vẫn đang ở: lễ tân vẫn xem được.
    await call(a.tokens.LT, 'get', `/stay-guests/${id}`).expect(200);
  });
});

describe('quyen (muc 11)', () => {
  it('ke toan khong xem, khong nhap duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(a.tokens.KT, 'get', `/booking-rooms/${stayId}/guests`).expect(
      403,
    );
    await addGuest(a.tokens.KT, stayId).expect(403);
    await call(a.tokens.KT, 'get', `/stay-guests/${id}`).expect(403);
    await call(a.tokens.KT, 'put', `/stay-guests/${id}`, PROFILE).expect(403);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
  });

  it('chua dang nhap thi 401', async () => {
    await request(app.getHttpServer())
      .get(`/stay-guests/${UNKNOWN}`)
      .expect(401);
  });

  it('khach san khac thi 404', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(b.tokens.CHU, 'get', `/stay-guests/${id}`).expect(404);
    await call(b.tokens.CHU, 'put', `/stay-guests/${id}`, PROFILE).expect(404);
    await call(b.tokens.CHU, 'get', `/booking-rooms/${stayId}/guests`).expect(
      404,
    );
    await addGuest(b.tokens.CHU, stayId).expect(404);
    await call(a.tokens.LT, 'get', `/stay-guests/${UNKNOWN}`).expect(404);
  });

  it('khach cu: le tan khong xem duoc, chu va quan ly xem duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);

    await call(a.tokens.LT, 'get', `/stay-guests/${id}`).expect(403);
    await call(a.tokens.LT, 'get', `/booking-rooms/${stayId}/guests`).expect(
      403,
    );
    await call(a.tokens.LT, 'put', `/stay-guests/${id}`, PROFILE).expect(403);
    await addGuest(a.tokens.LT, stayId).expect(403);
    for (const who of ['CHU', 'QL']) {
      await call(a.tokens[who], 'get', `/stay-guests/${id}`).expect(200);
    }
    const entries = await auditOf(id);
    expect(entries.map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.viewed',
      'stay_guest.viewed',
    ]);
    expect(entries[1].details).toEqual({ past: true });
  });
});

describe('chua co khoa ma hoa', () => {
  it('khong nhap, khong xem duoc (503); danh sach van tra', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const plain = await createApp(undefined);
    try {
      const login = await request(plain.getHttpServer())
        .post('/auth/login')
        .send({ hotelCode: 'KSA', staffCode: 'LT', password: PASSWORD })
        .expect(200);
      const token = (login.body as { token: string }).token;
      await call(
        token,
        'post',
        `/booking-rooms/${stayId}/guests`,
        PROFILE,
        plain,
      ).expect(503);
      await call(token, 'get', `/stay-guests/${id}`, undefined, plain).expect(
        503,
      );
      const list = await call(
        token,
        'get',
        `/booking-rooms/${stayId}/guests`,
        undefined,
        plain,
      ).expect(200);
      expect(list.body).toMatchObject({ encryptionAvailable: false });
    } finally {
      await plain.close();
      process.env[FIELD_KEYS_ENV] = KEYS;
    }
  });
});
