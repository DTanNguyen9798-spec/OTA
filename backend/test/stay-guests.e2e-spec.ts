// Hồ sơ khai lưu trú (mục 5, quyền mục 11 docs/nghiep-vu-khach-san.md).
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AuditService } from '../src/audit/audit.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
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
/** Những chuỗi không được lọt vào danh sách và nhật ký. */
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
  declarationStatus?: string;
  declaredAt?: string | null;
  updatedAt?: string;
  profile?: Record<string, string | null>;
}
interface PendingBody {
  stays: {
    bookingRoomId: string;
    roomCode: string;
    guestCount: number;
    guests: {
      id: string;
      position: number;
      declarationStatus: string;
      updatedAt: string;
    }[];
  }[];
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
  method: 'get' | 'post' | 'put' | 'delete',
  path: string,
  body?: object,
) => {
  const req = request(app.getHttpServer())
    [method](path)
    .set('Authorization', `Bearer ${token}`);
  return body ? req.send(body) : req;
};

async function booked(hotel: Hotel, channelCode = 'zalo') {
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
  const { rows } = await pool.query<{ id: string }>(
    'SELECT id FROM booking_rooms WHERE booking_id = $1',
    [bookingId],
  );
  return { bookingId, stayId: rows[0].id };
}

async function checkedIn(hotel: Hotel, room = '102', channelCode = 'zalo') {
  const stay = await booked(hotel, channelCode);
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

const markDeclared = (token: string, id: string) =>
  call(token, 'post', `/stay-guests/${id}/declaration`);

const pending = (token: string, scope?: string) =>
  call(
    token,
    'get',
    `/stay-declarations/pending${scope ? `?scope=${scope}` : ''}`,
  );

const auditOf = async (id: string) =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, details FROM audit_log
       WHERE target_type = 'stay_guest' AND target_id = $1 ORDER BY id`,
      [id],
    )
  ).rows;

async function createApp() {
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
  app = await createApp();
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
    UPDATE hotels SET guest_anonymous = false;
    UPDATE platform_settings SET guest_app_anonymous = true;`);
});

describe('nhap ho so', () => {
  it('le tan nhap duoc, luu chu thuong, nhat ky khong co du lieu khach', async () => {
    const { stayId } = await checkedIn(a);
    const created = await addGuest(a.tokens.LT, stayId).expect(201);
    const body = created.body as GuestBody;
    expect(body).toMatchObject({
      bookingRoomId: stayId,
      missingFields: [],
      profile: { ...PROFILE, nationality: 'VN' },
    });

    // Chữ thường trong database (chốt 15/12/2026), đúng cột, đã chuẩn hoá.
    const { rows } = await pool.query<Record<string, unknown>>(
      `SELECT full_name, to_char(birth_date, 'YYYY-MM-DD') AS birth_date,
         document_number, nationality FROM stay_guests WHERE id = $1`,
      [body.id],
    );
    expect(rows[0]).toEqual({
      full_name: PROFILE.fullName,
      birth_date: PROFILE.birthDate,
      document_number: PROFILE.documentNumber,
      nationality: 'VN',
    });

    const entries = await auditOf(body.id);
    expect(entries.map((e) => e.action)).toEqual(['stay_guest.created']);
    expect(entries[0].details).toEqual({ bookingRoomId: stayId });
  });

  it('khach khong den: khong nhap ho so duoc, ke ca Chu', async () => {
    const { stayId } = await booked(a);
    await call(a.tokens.LT, 'post', `/booking-rooms/${stayId}/no-show`).expect(
      200,
    );
    const response = await addGuest(a.tokens.CHU, stayId).expect(409);
    expect(response.body).toMatchObject({ errorCode: 'stay_not_open' });
    const { rows } = await pool.query(
      'SELECT 1 FROM stay_guests WHERE booking_room_id = $1',
      [stayId],
    );
    expect(rows).toEqual([]);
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

  it('cau bao kiem tra du lieu bang tieng Viet', async () => {
    const { stayId } = await checkedIn(a);
    const errorOf = async (bad: object) =>
      JSON.stringify(
        (await addGuest(a.tokens.LT, stayId, bad).expect(400)).body,
      );
    expect(await errorOf({ fullName: 'x'.repeat(101) })).toContain(
      'Tối đa 100 ký tự',
    );
    // Schema không tự đặt câu: dùng tiếng Việt có sẵn của zod.
    const fallback = await errorOf({ gender: 'x' });
    expect(fallback).toContain('không hợp lệ');
    expect(fallback).not.toContain('Invalid');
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

describe('hai nguoi cung sua mot ho so', () => {
  const put = (id: string, body: object) =>
    call(a.tokens.LT, 'put', `/stay-guests/${id}`, body);

  it('luu tren ban cu thi 409, khong mat du lieu nguoi truoc; gui lai y nguyen thi 200', async () => {
    const { stayId } = await checkedIn(a);
    const { documentNumber, ...partial } = PROFILE;
    const seen = (await addGuest(a.tokens.LT, stayId, partial).expect(201))
      .body as GuestBody;
    const expectedUpdatedAt = seen.updatedAt;

    const first = { ...partial, documentNumber, expectedUpdatedAt };
    const saved = (await put(seen.id, first).expect(200)).body as GuestBody;
    const stale = await put(seen.id, {
      ...partial,
      phone: '0909999999',
      expectedUpdatedAt,
    }).expect(409);
    expect(stale.body).toMatchObject({ errorCode: 'stay_guest_changed' });
    // Mất phản hồi rồi gửi lại đúng bản đã lưu: không coi là đổi.
    await put(seen.id, first).expect(200);

    const { rows } = await pool.query<{
      document_number: string;
      phone: string;
    }>('SELECT document_number, phone FROM stay_guests WHERE id = $1', [
      seen.id,
    ]);
    expect(rows[0]).toEqual({
      document_number: documentNumber,
      phone: PROFILE.phone,
    });
    // Mở lại bản mới thì lưu được.
    await put(seen.id, {
      ...PROFILE,
      phone: '0909999999',
      expectedUpdatedAt: saved.updatedAt,
    }).expect(200);
    await put(seen.id, { ...PROFILE, expectedUpdatedAt: 'hom qua' }).expect(
      400,
    );
  });

  it('bam da khai tren ban cu thi 409, khong ghi lan khai; danh sach moi thi khai duoc', async () => {
    const { stayId } = await checkedIn(a);
    const seen = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await put(seen.id, { ...PROFILE, documentNumber: '079090009999' }).expect(
      200,
    );
    const declare = (expectedUpdatedAt?: string) =>
      call(a.tokens.LT, 'post', `/stay-guests/${seen.id}/declaration`, {
        expectedUpdatedAt,
      });
    const stale = await declare(seen.updatedAt).expect(409);
    expect(stale.body).toMatchObject({ errorCode: 'stay_guest_changed' });
    const { rows } = await pool.query(
      'SELECT 1 FROM stay_declarations WHERE stay_guest_id = $1',
      [seen.id],
    );
    expect(rows).toEqual([]);

    const list = (await pending(a.tokens.LT).expect(200)).body as PendingBody;
    const guest = list.stays
      .flatMap((s) => s.guests)
      .find((g) => g.id === seen.id);
    const done = await declare(guest?.updatedAt).expect(200);
    expect(done.body).toMatchObject({ declarationStatus: 'declared' });
  });

  it('nhap ho so dung luc don dang huy: cho huy xong roi bao 409', async () => {
    const { bookingId, stayId } = await booked(a);
    const blocker = await pool.connect();
    try {
      await blocker.query('BEGIN');
      await blocker.query(
        `UPDATE bookings SET status = 'cancelled' WHERE id = $1`,
        [bookingId],
      );
      const adding = addGuest(a.tokens.LT, stayId).then((r) => r);
      let waiting = 0;
      for (let i = 0; i < 100 && waiting < 1; i++) {
        await new Promise((r) => setTimeout(r, 50));
        const { rows } = await pool.query<{ n: number }>(
          `SELECT count(*)::int AS n FROM pg_stat_activity
           WHERE datname = current_database() AND wait_event_type = 'Lock'`,
        );
        waiting = rows[0].n;
      }
      await blocker.query('COMMIT');
      const response = await adding;
      expect(waiting).toBe(1);
      expect(response.status).toBe(409);
      expect(response.body).toMatchObject({ errorCode: 'stay_not_open' });
    } finally {
      await blocker.query('ROLLBACK').catch(() => undefined);
      blocker.release();
    }
    const { rows } = await pool.query(
      'SELECT 1 FROM stay_guests WHERE booking_room_id = $1',
      [stayId],
    );
    expect(rows).toEqual([]);
  });

  it('ky tu dieu khien thi 400, khong thanh loi may chu', async () => {
    const { stayId } = await checkedIn(a);
    for (const field of ['fullName', 'address']) {
      await addGuest(a.tokens.LT, stayId, {
        ...PROFILE,
        [field]: 'A\u0000B',
      }).expect(400);
    }
    // Dán từ Excel có tab, xuống dòng: vẫn lưu, thành dấu cách.
    const pasted = await addGuest(a.tokens.LT, stayId, {
      ...PROFILE,
      address: '12 Đường Thử\r\nQuận\t1',
    }).expect(201);
    expect((pasted.body as GuestBody).profile?.address).toBe(
      '12 Đường Thử Quận 1',
    );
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

  it('khach san bat an danh, khach dang o: le tan van xem duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await pool.query('UPDATE hotels SET guest_anonymous = true WHERE id = $1', [
      a.id,
    ]);
    await call(a.tokens.LT, 'get', `/stay-guests/${id}`).expect(200);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.viewed',
    ]);
  });

  it('khach san bat an danh, khach cu: xem day du tra 404, khong ghi nhat ky xem', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);
    await pool.query('UPDATE hotels SET guest_anonymous = true WHERE id = $1', [
      a.id,
    ]);
    for (const who of ['QL', 'CHU']) {
      const res = await call(a.tokens[who], 'get', `/stay-guests/${id}`).expect(
        404,
      );
      for (const secret of SECRETS) {
        expect(JSON.stringify(res.body)).not.toContain(secret);
      }
      // Sửa, khai, danh sách, thêm cũng 404.
      await call(a.tokens[who], 'put', `/stay-guests/${id}`, {
        ...PROFILE,
        address: '34 Đường Khác',
      }).expect(404);
      await markDeclared(a.tokens[who], id).expect(404);
      await call(
        a.tokens[who],
        'get',
        `/booking-rooms/${stayId}/guests`,
      ).expect(404);
      await addGuest(a.tokens[who], stayId).expect(404);
    }
    // Lễ tân (không có quyền khách cũ): 404 như hồ sơ không tồn tại, không phải 403.
    await call(a.tokens.LT, 'get', `/stay-guests/${id}`).expect(404);
    await call(a.tokens.LT, 'put', `/stay-guests/${id}`, PROFILE).expect(404);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
    const { rows } = await pool.query<{ address: string; n: number }>(
      `SELECT g.address, (SELECT count(*)::int FROM stay_declarations d
         WHERE d.stay_guest_id = g.id) AS n FROM stay_guests g WHERE g.id = $1`,
      [id],
    );
    expect(rows[0]).toEqual({ address: PROFILE.address, n: 0 });
  });

  it('nut an danh app Khach bat, don app Khach, khach cu: mo, sua, khai, nhap, danh sach 404', async () => {
    const past = await checkedIn(a, '102', 'direct');
    const { id } = (await addGuest(a.tokens.LT, past.stayId).expect(201))
      .body as GuestBody;
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${past.stayId}/check-out`,
    ).expect(200);
    // Khách đang ở, cùng kênh app Khách: vẫn thấy hồ sơ.
    const staying = await checkedIn(a, '202', 'direct');
    const { id: stayingId } = (
      await addGuest(a.tokens.LT, staying.stayId, {
        ...PROFILE,
        documentNumber: '079090005678',
      }).expect(201)
    ).body as GuestBody;
    // Nút khách sạn tắt (beforeEach), nút app Khách bật.

    for (const who of ['QL', 'CHU', 'LT']) {
      const res = await call(a.tokens[who], 'get', `/stay-guests/${id}`).expect(
        404,
      );
      for (const secret of SECRETS) {
        expect(JSON.stringify(res.body)).not.toContain(secret);
      }
      await call(a.tokens[who], 'put', `/stay-guests/${id}`, {
        ...PROFILE,
        address: '34 Đường Khác',
      }).expect(404);
      await markDeclared(a.tokens[who], id).expect(404);
      await addGuest(a.tokens[who], past.stayId).expect(404);
    }
    for (const who of ['QL', 'CHU']) {
      const list = await call(
        a.tokens[who],
        'get',
        `/booking-rooms/${past.stayId}/guests`,
      ).expect(404);
      expect(JSON.stringify(list.body)).not.toContain(id);
    }
    const current = await call(
      a.tokens.LT,
      'get',
      `/booking-rooms/${staying.stayId}/guests`,
    ).expect(200);
    expect(
      (current.body as { guests: GuestBody[] }).guests.map((g) => g.id),
    ).toEqual([stayingId]);
    await call(a.tokens.LT, 'get', `/stay-guests/${stayingId}`).expect(200);

    // Không ghi gì vào hồ sơ khách cũ.
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
    const { rows } = await pool.query<{
      address: string;
      n: number;
      g: number;
    }>(
      `SELECT g.address,
         (SELECT count(*)::int FROM stay_declarations d WHERE d.stay_guest_id = g.id) AS n,
         (SELECT count(*)::int FROM stay_guests x WHERE x.booking_room_id = $2) AS g
       FROM stay_guests g WHERE g.id = $1`,
      [id, past.stayId],
    );
    expect(rows[0]).toEqual({ address: PROFILE.address, n: 0, g: 1 });

    // Đối chứng: tắt nút app Khách thì chủ mở lại được.
    await pool.query(
      'UPDATE platform_settings SET guest_app_anonymous = false',
    );
    await call(a.tokens.CHU, 'get', `/stay-guests/${id}`).expect(200);
    const list = await call(
      a.tokens.CHU,
      'get',
      `/booking-rooms/${past.stayId}/guests`,
    ).expect(200);
    expect(
      (list.body as { guests: GuestBody[] }).guests.map((g) => g.id),
    ).toEqual([id]);
  });

  it('nut an danh app Khach bat khong che khach cu don kenh khac', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);
    await call(a.tokens.CHU, 'get', `/stay-guests/${id}`).expect(200);
    const list = await call(
      a.tokens.CHU,
      'get',
      `/booking-rooms/${stayId}/guests`,
    ).expect(200);
    expect(
      (list.body as { guests: GuestBody[] }).guests.map((g) => g.id),
    ).toEqual([id]);
  });

  it('khach san bat an danh, khach dang o: van sua va khai duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await pool.query('UPDATE hotels SET guest_anonymous = true WHERE id = $1', [
      a.id,
    ]);
    await call(a.tokens.LT, 'put', `/stay-guests/${id}`, {
      ...PROFILE,
      address: '34 Đường Khác',
    }).expect(200);
    await markDeclared(a.tokens.LT, id).expect(200);
    const list = await call(
      a.tokens.LT,
      'get',
      `/booking-rooms/${stayId}/guests`,
    ).expect(200);
    expect(
      (list.body as { guests: GuestBody[] }).guests.map((g) => g.id),
    ).toEqual([id]);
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

describe('xoa ho so nhap nham (muc 5)', () => {
  const remove = (token: string, id: string) =>
    call(token, 'delete', `/stay-guests/${id}`);
  const exists = async (id: string) =>
    (await pool.query('SELECT 1 FROM stay_guests WHERE id = $1', [id]))
      .rowCount === 1;

  it('chu xoa duoc: mat han, nhat ky khong co du lieu khach, xoa lai thi 404', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await remove(a.tokens.CHU, id).expect(204);
    expect(await exists(id)).toBe(false);
    await remove(a.tokens.CHU, id).expect(404);
    const entries = await auditOf(id);
    expect(entries.map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.deleted',
    ]);
    expect(entries[1].details).toEqual({ bookingRoomId: stayId });
    for (const secret of SECRETS) {
      expect(JSON.stringify(entries)).not.toContain(secret);
    }
  });

  it('khong phai chu thi 403, khach san khac hoac khong co thi 404', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    for (const who of ['QL', 'LT', 'KT']) {
      await remove(a.tokens[who], id).expect(403);
    }
    await remove(b.tokens.CHU, id).expect(404);
    await remove(a.tokens.CHU, UNKNOWN).expect(404);
    expect(await exists(id)).toBe(true);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
  });

  it('da danh dau khai thi 409, ho so va lan khai con nguyen', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await markDeclared(a.tokens.LT, id).expect(200);
    const res = await remove(a.tokens.CHU, id).expect(409);
    expect(res.body).toMatchObject({ errorCode: 'stay_guest_declared' });
    expect(await exists(id)).toBe(true);
    const { rows } = await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM stay_declarations WHERE stay_guest_id = $1',
      [id],
    );
    expect(rows[0].n).toBe(1);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.declared',
    ]);
  });

  it('khach san bat an danh, khach cu: chua khai va da khai deu 404, ho so con nguyen', async () => {
    const { stayId } = await checkedIn(a);
    const undeclared = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const declared = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await markDeclared(a.tokens.LT, declared.id).expect(200);
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);
    await pool.query('UPDATE hotels SET guest_anonymous = true WHERE id = $1', [
      a.id,
    ]);
    // Cùng phản hồi với hồ sơ không tồn tại: không lộ hồ sơ có hay không, đã khai hay chưa.
    const unknown = await remove(a.tokens.CHU, UNKNOWN).expect(404);
    for (const { id } of [undeclared, declared]) {
      const res = await remove(a.tokens.CHU, id).expect(404);
      expect(res.body).toEqual(unknown.body);
      expect(await exists(id)).toBe(true);
      expect((await auditOf(id)).map((e) => e.action)).not.toContain(
        'stay_guest.deleted',
      );
    }
  });

  it('khach san bat an danh, khach dang o: chu van xoa duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await pool.query('UPDATE hotels SET guest_anonymous = true WHERE id = $1', [
      a.id,
    ]);
    await remove(a.tokens.CHU, id).expect(204);
    expect(await exists(id)).toBe(false);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.deleted',
    ]);
  });

  it('ghi nhat ky loi thi khong xoa', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const record = vi
      .spyOn(app.get(AuditService, { strict: false }), 'record')
      .mockRejectedValue(new Error('nhat ky hong'));
    try {
      await remove(a.tokens.CHU, id).expect(500);
      expect(record).toHaveBeenCalledOnce();
    } finally {
      record.mockRestore();
    }
    expect(await exists(id)).toBe(true);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
  });
});

describe('trang thai khai (muc 5)', () => {
  it('chua khai -> da khai; sua ho so thi bao da cap nhat; bam lai khong ghi trung', async () => {
    const { stayId } = await checkedIn(a);
    const created = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    expect(created).toMatchObject({
      declarationStatus: 'not_declared',
      declaredAt: null,
    });
    const { id } = created;

    const first = await markDeclared(a.tokens.LT, id).expect(200);
    expect(first.body).toMatchObject({ id, declarationStatus: 'declared' });
    expect((first.body as GuestBody).declaredAt).toEqual(expect.any(String));
    expect(first.body).not.toHaveProperty('profile');
    // Bấm lại khi hồ sơ chưa đổi: không thêm lần khai, không thêm nhật ký.
    await markDeclared(a.tokens.LT, id).expect(200);

    await call(a.tokens.LT, 'put', `/stay-guests/${id}`, {
      ...PROFILE,
      address: '34 Đường Khác',
    }).expect(200);
    const list = await call(
      a.tokens.LT,
      'get',
      `/booking-rooms/${stayId}/guests`,
    ).expect(200);
    expect((list.body as { guests: GuestBody[] }).guests[0]).toMatchObject({
      declarationStatus: 'outdated',
    });
    // Khai lại sau khi sửa: thành lần khai mới.
    await markDeclared(a.tokens.LT, id).expect(200);

    const { rows } = await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM stay_declarations WHERE stay_guest_id = $1',
      [id],
    );
    expect(rows[0].n).toBe(2);
    const entries = await auditOf(id);
    expect(entries.map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.declared',
      'stay_guest.updated',
      'stay_guest.declared',
    ]);
    expect(entries[1].details).toEqual({
      again: false,
      missingFields: 0,
      past: false,
    });
    expect(entries[3].details).toMatchObject({ again: true });
    for (const secret of SECRETS) {
      expect(JSON.stringify(entries)).not.toContain(secret);
    }
  });

  it('bam khai hai lan cung luc chi ghi mot lan khai, mot dong nhat ky', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;

    // Giữ khoá dòng hồ sơ để hai yêu cầu cùng xếp hàng chờ, rồi nhả cùng lúc.
    const blocker = await pool.connect();
    let both: Promise<unknown> | undefined;
    let open = false;
    try {
      await blocker.query('BEGIN');
      open = true;
      await blocker.query(
        'SELECT 1 FROM stay_guests WHERE id = $1 FOR UPDATE',
        [id],
      );
      // `.then` gửi yêu cầu ngay, không chờ nhau.
      const pending = Promise.all([
        markDeclared(a.tokens.LT, id).then((r) => r),
        markDeclared(a.tokens.LT, id).then((r) => r),
      ]);
      both = pending;
      let waiting = 0;
      for (let i = 0; i < 100; i++) {
        const { rows } = await pool.query<{ n: number }>(
          `SELECT count(*)::int AS n FROM pg_stat_activity
           WHERE datname = current_database() AND wait_event_type = 'Lock'`,
        );
        waiting = rows[0].n;
        if (waiting >= 2) break;
        await new Promise((r) => setTimeout(r, 50));
      }
      // Cả hai yêu cầu phải thật sự xếp hàng chờ khoá, không thì test không chứng minh gì.
      expect(waiting).toBeGreaterThanOrEqual(2);
      await blocker.query('COMMIT');
      open = false;
      const responses = await pending;
      for (const res of responses) {
        expect(res.status).toBe(200);
        expect(res.body).toMatchObject({ id, declarationStatus: 'declared' });
      }
    } finally {
      // Lỗi giữa chừng: nhả khoá để hai yêu cầu không treo, rồi mới trả kết nối.
      if (open) await blocker.query('ROLLBACK').catch(() => undefined);
      blocker.release();
      await both?.catch(() => undefined);
    }

    const { rows } = await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM stay_declarations WHERE stay_guest_id = $1',
      [id],
    );
    expect(rows[0].n).toBe(1);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
      'stay_guest.declared',
    ]);
  });

  it('danh sach con thieu: phong chua nhap ai, nguoi chua khai; khong co du lieu khach', async () => {
    const empty = await checkedIn(a, '102');
    const full = await checkedIn(a, '202');
    const g1 = (await addGuest(a.tokens.LT, full.stayId).expect(201))
      .body as GuestBody;
    const g2 = (
      await addGuest(a.tokens.LT, full.stayId, {
        fullName: 'Khách Hai',
      }).expect(201)
    ).body as GuestBody;
    await markDeclared(a.tokens.LT, g1.id).expect(200);

    const res = await pending(a.tokens.LT).expect(200);
    const body = res.body as PendingBody;
    expect(body.truncated).toBe(false);
    expect(body.stays).toHaveLength(2);
    expect(
      body.stays.find((s) => s.bookingRoomId === empty.stayId),
    ).toMatchObject({ roomCode: '102', guestCount: 0, guests: [] });
    expect(
      body.stays.find((s) => s.bookingRoomId === full.stayId),
    ).toMatchObject({
      roomCode: '202',
      guestCount: 2,
      guests: [{ id: g2.id, position: 2, declarationStatus: 'not_declared' }],
    });
    for (const secret of [...SECRETS, 'Hai']) {
      expect(JSON.stringify(res.body)).not.toContain(secret);
    }

    await markDeclared(a.tokens.LT, g2.id).expect(200);
    const after = (await pending(a.tokens.LT).expect(200)).body as PendingBody;
    expect(after.stays.map((s) => s.bookingRoomId)).toEqual([empty.stayId]);

    // Khách sạn khác không thấy.
    const other = (await pending(b.tokens.CHU).expect(200)).body as PendingBody;
    expect(other.stays).toEqual([]);
  });

  it('chuyen phong: nguoi nhap o luot cu hien o luot moi', async () => {
    const { stayId } = await checkedIn(a, '102');
    await addGuest(a.tokens.LT, stayId).expect(201);
    const moved = await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/move`,
      { roomId: a.rooms['202'] },
    ).expect(200);
    const { bookingRoomId } = moved.body as { bookingRoomId: string };
    const body = (await pending(a.tokens.LT).expect(200)).body as PendingBody;
    expect(body.stays).toEqual([
      expect.objectContaining({
        bookingRoomId,
        roomCode: '202',
        guestCount: 1,
      }),
    ]);
  });

  it('chua nhan phong thi 409, khong ghi lan khai', async () => {
    const { stayId } = await booked(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    const res = await markDeclared(a.tokens.LT, id).expect(409);
    expect(res.body).toMatchObject({ errorCode: 'stay_not_checked_in' });
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
  });

  it('quyen: ke toan 403, khach san khac 404, scope sai 400', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await pending(a.tokens.KT).expect(403);
    await markDeclared(a.tokens.KT, id).expect(403);
    await markDeclared(b.tokens.CHU, id).expect(404);
    await markDeclared(a.tokens.LT, UNKNOWN).expect(404);
    await pending(a.tokens.LT, 'all').expect(400);
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'stay_guest.created',
    ]);
  });

  it('khach da tra phong: le tan khong xem, khong danh dau; chu va quan ly duoc', async () => {
    const { stayId } = await checkedIn(a);
    const { id } = (await addGuest(a.tokens.LT, stayId).expect(201))
      .body as GuestBody;
    await call(
      a.tokens.LT,
      'post',
      `/booking-rooms/${stayId}/check-out`,
    ).expect(200);

    const current = (await pending(a.tokens.LT).expect(200))
      .body as PendingBody;
    expect(current.stays).toEqual([]);
    await pending(a.tokens.LT, 'past').expect(403);
    await markDeclared(a.tokens.LT, id).expect(403);

    const past = (await pending(a.tokens.QL, 'past').expect(200))
      .body as PendingBody;
    expect(past.stays.map((s) => s.bookingRoomId)).toEqual([stayId]);
    await markDeclared(a.tokens.CHU, id).expect(200);
    const entries = await auditOf(id);
    expect(entries.at(-1)).toMatchObject({
      action: 'stay_guest.declared',
      details: { past: true },
    });
    expect(
      ((await pending(a.tokens.QL, 'past').expect(200)).body as PendingBody)
        .stays,
    ).toEqual([]);
  });

  it('danh sach khach cu theo hai nut an danh: bat thi khong lo gi, tat thi tra du', async () => {
    const checkOut = (stayId: string) =>
      call(a.tokens.LT, 'post', `/booking-rooms/${stayId}/check-out`).expect(
        200,
      );
    // Khách cũ: kênh khác, app Khách, và một lượt chưa nhập hồ sơ nào.
    const zalo = await checkedIn(a, '102');
    await addGuest(a.tokens.LT, zalo.stayId).expect(201);
    await checkOut(zalo.stayId);
    const direct = await checkedIn(a, '102', 'direct');
    await addGuest(a.tokens.LT, direct.stayId).expect(201);
    await checkOut(direct.stayId);
    const empty = await checkedIn(a, '102');
    await checkOut(empty.stayId);
    // Khách đang ở, đơn app Khách.
    const staying = await checkedIn(a, '202', 'direct');
    await addGuest(a.tokens.LT, staying.stayId).expect(201);

    const list = async (token: string, scope?: string) =>
      (await pending(token, scope).expect(200)).body as PendingBody;
    const ids = (body: PendingBody) =>
      body.stays.map((s) => s.bookingRoomId).sort();
    const setFlags = async (hotel: boolean, guestApp: boolean) => {
      await pool.query('UPDATE hotels SET guest_anonymous = $2 WHERE id = $1', [
        a.id,
        hotel,
      ]);
      await pool.query(
        'UPDATE platform_settings SET guest_app_anonymous = $1',
        [guestApp],
      );
    };

    const all = [zalo.stayId, direct.stayId, empty.stayId].sort();
    const notDirect = [zalo.stayId, empty.stayId].sort();
    for (const [hotel, guestApp, expected] of [
      [false, false, all],
      [false, true, notDirect],
      [true, false, []],
      [true, true, []],
    ] as [boolean, boolean, string[]][]) {
      await setFlags(hotel, guestApp);
      for (const role of ['CHU', 'QL']) {
        const past = await list(a.tokens[role], 'past');
        expect(ids(past)).toEqual(expected);
        expect(past.truncated).toBe(false);
      }
      // Khách đang ở không bị ảnh hưởng.
      const current = await list(a.tokens.LT);
      expect(ids(current)).toEqual([staying.stayId]);
      expect(current.stays[0].guests).toHaveLength(1);
    }
  });
});
