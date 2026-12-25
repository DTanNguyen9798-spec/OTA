import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { BookingService } from '../src/booking/booking.service.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let bookings: BookingService;
let hotelA: string;
let hotelB: string;
const tokens: Record<string, string> = {};
const ids: Record<string, string> = {};

const http = () => request(app.getHttpServer());
const post = (who: string, path: string, body: object) =>
  http().post(path).set('Authorization', `Bearer ${tokens[who]}`).send(body);
const addType = (who: string, body: object) =>
  post(who, '/hotel/room-types', body);
const addRoom = (who: string, body: object) => post(who, '/hotel/rooms', body);

const newType = async (code: string, who = 'CHU') =>
  (
    (await addType(who, { code, name: code }).expect(201)).body as {
      id: string;
    }
  ).id;

const DATE = futureDate();
const at = (time: string) => new Date(`${DATE}T${time}:00+07:00`);
const hold = (roomTypeId: string, from = '14:00', to = '16:00') =>
  bookings.hold(
    { hotelId: hotelA, staffId: ids.LT },
    {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId,
          stayType: 'hour' as const,
          startsAt: at(from),
          endsAt: at(to),
        },
      ],
    },
  );
const stock = async (roomTypeId: string) =>
  (
    await pool.query<{ total_rooms: number; held: number }>(
      `SELECT DISTINCT total_rooms, held FROM room_availability
       WHERE room_type_id = $1 AND held > 0`,
      [roomTypeId],
    )
  ).rows;
const countRooms = async (roomTypeId: string) =>
  (
    await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM rooms WHERE room_type_id = $1',
      [roomTypeId],
    )
  ).rows[0].n;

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
  bookings = app.get(BookingService, { strict: false });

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

describe('POST /hotel/room-types', () => {
  it('chủ, quản lý thêm được; hạng mới xếp cuối; trùng mã 409; khách sạn khác dùng lại mã được', async () => {
    const first = await addType('CHU', { code: 'std', name: 'Std' }).expect(
      201,
    );
    expect(first.body).toEqual({
      id: expect.any(String) as string,
      code: 'STD',
      name: 'Std',
      sortOrder: 1,
      description: '',
      amenities: [],
    });
    const second = await addType('QL', { code: 'DLX', name: 'Dlx' });
    expect(second.status).toBe(201);
    expect(second.body).toMatchObject({ sortOrder: 2 });

    const again = await addType('CHU', { code: 'STD', name: 'Khac' });
    expect(again.status).toBe(409);
    expect(again.body).toMatchObject({ errorCode: 'room_type_code_taken' });
    await addType('CHUB', { code: 'STD', name: 'Std B' }).expect(201);

    const { rows } = await pool.query(
      `SELECT actor_id, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action = 'room_type.created' ORDER BY id`,
      [hotelA],
    );
    expect(rows).toEqual([
      {
        actor_id: ids.CHU,
        target_id: (first.body as { id: string }).id,
        details: { code: 'STD', name: 'Std' },
      },
      {
        actor_id: ids.QL,
        target_id: (second.body as { id: string }).id,
        details: { code: 'DLX', name: 'Dlx' },
      },
    ]);
  });

  it('lễ tân, kế toán 403; chưa đăng nhập 401; sai dạng 400', async () => {
    const body = { code: 'CAM', name: 'Cam' };
    for (const who of ['LT', 'KT']) await addType(who, body).expect(403);
    await http().post('/hotel/room-types').send(body).expect(401);
    await addType('CHU', { ...body, hotelId: hotelB }).expect(400);
  });
});

describe('PATCH /hotel/room-types/:id', () => {
  const rename = (who: string, id: string, body: object) =>
    http()
      .patch(`/hotel/room-types/${id}`)
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body);

  it('đổi tên, giữ mã và thứ tự; chỗ đang giữ không đổi; chỉ ghi nhật ký khi đổi thật', async () => {
    const type = await newType('TEN');
    await addRoom('CHU', { roomTypeId: type, code: 'TEN1' }).expect(201);
    await hold(type);
    for (const who of ['QL', 'CHU']) {
      const res = await rename(who, type, { name: ' Tên mới ' }).expect(200);
      expect(res.body).toEqual({
        id: type,
        code: 'TEN',
        name: 'Tên mới',
        sortOrder: expect.any(Number) as number,
        description: '',
        amenities: [],
      });
    }
    expect(await stock(type)).toEqual([{ total_rooms: 1, held: 1 }]);
    const { rows } = await pool.query(
      `SELECT actor_id, details FROM audit_log
       WHERE target_id = $1 AND action = 'room_type.updated'`,
      [type],
    );
    expect(rows).toEqual([
      { actor_id: ids.QL, details: { nameFrom: 'TEN', nameTo: 'Tên mới' } },
    ]);
  });

  it('mô tả, tiện ích: lưu, ghi nhật ký; app cũ chỉ gửi tên không xoá', async () => {
    const type = await newType('MOTA');
    await rename('QL', type, {
      description: ' Phòng rộng ',
      amenities: ['Wi-Fi', 'Bồn tắm'],
    }).expect(200);
    // App cũ chỉ gửi tên; gửi một trường không đụng trường kia.
    await rename('CHU', type, { name: 'Đổi tên' }).expect(200);
    const kept = await rename('CHU', type, { amenities: ['Wi-Fi'] });
    expect(kept.body).toMatchObject({
      name: 'Đổi tên',
      description: 'Phòng rộng',
      amenities: ['Wi-Fi'],
    });
    const listed = await http()
      .get('/hotel/room-rates')
      .set('Authorization', `Bearer ${tokens.CHU}`)
      .expect(200);
    expect(
      (listed.body as { roomTypeId: string }[]).find(
        (t) => t.roomTypeId === type,
      ),
    ).toMatchObject({ description: 'Phòng rộng', amenities: ['Wi-Fi'] });
    const { rows } = await pool.query<{ details: object }>(
      `SELECT details FROM audit_log
       WHERE target_id = $1 AND action = 'room_type.updated' ORDER BY id`,
      [type],
    );
    expect(rows.map((r) => r.details)).toEqual([
      {
        descriptionFrom: '',
        descriptionTo: 'Phòng rộng',
        amenitiesFrom: '',
        amenitiesTo: 'Wi-Fi, Bồn tắm',
      },
      { nameFrom: 'MOTA', nameTo: 'Đổi tên' },
      { amenitiesFrom: 'Wi-Fi, Bồn tắm', amenitiesTo: 'Wi-Fi' },
    ]);
  });

  it('hai người sửa: expected đã cũ thì 409, không đè', async () => {
    const type = await newType('DE');
    const expected = { description: '', amenities: [] };
    await rename('CHU', type, { amenities: ['TV'], expected }).expect(200);
    const stale = await rename('QL', type, {
      amenities: ['Wi-Fi'],
      expected,
    }).expect(409);
    expect(stale.body).toMatchObject({ errorCode: 'room_type_info_changed' });
    // Gửi lại đúng nội dung đã lưu (mất mạng) thì không 409.
    await rename('CHU', type, { amenities: ['TV'], expected }).expect(200);
    await rename('CHU', type, { amenities: ['***'] }).expect(400);
    const { rows } = await pool.query(
      'SELECT amenities FROM room_types WHERE id = $1',
      [type],
    );
    expect(rows).toEqual([{ amenities: ['TV'] }]);
  });

  it('database tự chặn mô tả quá dài và tiện ích sai', async () => {
    const type = await newType('CHECK');
    const many = Array.from({ length: 21 }, (_, i) => `muc ${i}`);
    for (const [column, value, constraint] of [
      ['description', 'a'.repeat(501), 'room_types_description_length'],
      ['amenities', many, 'room_types_amenities_valid'],
      ['amenities', ['a'.repeat(41)], 'room_types_amenities_valid'],
      ['amenities', ['  '], 'room_types_amenities_valid'],
      ['amenities', [null], 'room_types_amenities_valid'],
    ] as const) {
      await expect(
        pool.query(`UPDATE room_types SET ${column} = $2 WHERE id = $1`, [
          type,
          value,
        ]),
      ).rejects.toMatchObject({ constraint });
    }
  });

  it('phân quyền, khách sạn khác 404, sai dạng 400', async () => {
    const type = await newType('TENPQ');
    const body = { name: 'Khac' };
    for (const who of ['LT', 'KT']) await rename(who, type, body).expect(403);
    await http().patch(`/hotel/room-types/${type}`).send(body).expect(401);
    await rename('CHUB', type, body).expect(404);
    await rename('CHU', 'x', body).expect(400);
    await rename('CHU', type, { ...body, code: 'KHAC' }).expect(400);
    const text = { description: 'Khac', amenities: ['TV'] };
    for (const who of ['LT', 'KT']) await rename(who, type, text).expect(403);
    await rename('CHUB', type, text).expect(404);
    await rename('CHU', type, { description: 'a'.repeat(501) }).expect(400);
    const { rows } = await pool.query(
      'SELECT code, name FROM room_types WHERE id = $1',
      [type],
    );
    expect(rows).toEqual([{ code: 'TENPQ', name: 'TENPQ' }]);
  });
});

describe('POST /hotel/rooms', () => {
  it('phân quyền, hạng khách sạn khác 404, trùng mã 409 kể cả phòng đang ngừng', async () => {
    const type = await newType('PQ');
    const typeB = await newType('PQ', 'CHUB');
    const body = { roomTypeId: type, code: 'p1' };
    for (const who of ['LT', 'KT']) await addRoom(who, body).expect(403);
    await http().post('/hotel/rooms').send(body).expect(401);
    await addRoom('CHU', { ...body, roomTypeId: typeB }).expect(404);
    expect(await countRooms(type)).toBe(0);

    const created = await addRoom('QL', body).expect(201);
    expect(created.body).toEqual({
      id: expect.any(String) as string,
      roomTypeId: type,
      code: 'P1',
      isActive: true,
    });
    await pool.query(`UPDATE rooms SET is_active = false WHERE id = $1`, [
      (created.body as { id: string }).id,
    ]);
    const again = await addRoom('CHU', body).expect(409);
    expect(again.body).toMatchObject({ errorCode: 'room_code_taken' });
    expect(await countRooms(type)).toBe(1);
    await addRoom('CHUB', { roomTypeId: typeB, code: 'P1' }).expect(201);
  });

  it('hạng chưa có phòng thì không giữ được; thêm phòng thì bán thêm đúng một, không hơn', async () => {
    const type = await newType('TON');
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });

    await addRoom('CHU', { roomTypeId: type, code: 'T1' }).expect(201);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });

    // Block đã có sẵn trong room_availability: tổng phòng phải tăng, chỗ đang giữ giữ nguyên.
    await addRoom('CHU', { roomTypeId: type, code: 'T2' }).expect(201);
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 1 }]);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 2 }]);
  });

  it('chỗ giữ hết hạn rồi mới thêm phòng: nhả đúng chỗ, không bán vượt', async () => {
    const type = await newType('HAN');
    await addRoom('CHU', { roomTypeId: type, code: 'H1' }).expect(201);
    const { bookingId } = await hold(type);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [bookingId],
    );
    await addRoom('CHU', { roomTypeId: type, code: 'H2' }).expect(201);
    await hold(type);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 2 }]);
  });

  it('thêm phòng đúng lúc nhiều người giữ chỗ: không bán vượt, tổng phòng không lệch', async () => {
    const type = await newType('DUA');
    await addRoom('CHU', { roomTypeId: type, code: 'D0' }).expect(201);
    const [added, held] = await Promise.all([
      Promise.all(
        ['D1', 'D2', 'D3'].map((code) =>
          addRoom('CHU', { roomTypeId: type, code }).then((r) => r.status),
        ),
      ),
      Promise.allSettled(Array.from({ length: 15 }, () => hold(type))),
    ]);
    expect(added).toEqual([201, 201, 201]);
    const won = held.filter((r) => r.status === 'fulfilled').length;
    expect(won).toBeGreaterThanOrEqual(1);
    expect(won).toBeLessThanOrEqual(4);
    expect(await stock(type)).toEqual([{ total_rooms: 4, held: won }]);

    // Phần còn lại bán được đúng tới 4.
    for (let i = won; i < 4; i++) await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
  });

  it('hai người thêm cùng mã một lúc: chỉ một phòng được tạo', async () => {
    const type = await newType('TRUNG');
    const statuses = await Promise.all(
      ['CHU', 'QL'].map((who) =>
        addRoom(who, { roomTypeId: type, code: 'X1' }).then((r) => r.status),
      ),
    );
    expect(statuses.sort((a, b) => a - b)).toEqual([201, 409]);
    expect(await countRooms(type)).toBe(1);
  });
});

describe('PATCH /hotel/rooms/:roomId (ngừng, bật lại)', () => {
  const setActive = (who: string, id: string, body: object) =>
    http()
      .patch(`/hotel/rooms/${id}`)
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body);
  const stop = (id: string) => setActive('CHU', id, { isActive: false });
  const start = (id: string) => setActive('CHU', id, { isActive: true });

  /** Hạng mới có `count` phòng, trả id hạng và id từng phòng. */
  const typeWithRooms = async (code: string, count: number) => {
    const type = await newType(code);
    const rooms: string[] = [];
    for (let i = 1; i <= count; i++) {
      const res = await addRoom('CHU', {
        roomTypeId: type,
        code: `${code}${i}`,
      }).expect(201);
      rooms.push((res.body as { id: string }).id);
    }
    return { type, rooms };
  };
  const isActive = async (id: string) =>
    (
      await pool.query<{ is_active: boolean }>(
        'SELECT is_active FROM rooms WHERE id = $1',
        [id],
      )
    ).rows[0].is_active;
  const auditOf = async (id: string) =>
    (
      await pool.query<{ action: string; actor_id: string; details: object }>(
        `SELECT action, actor_id, details FROM audit_log
         WHERE target_id = $1 AND action IN ('room.activated', 'room.deactivated')
         ORDER BY id`,
        [id],
      )
    ).rows;
  /** Bị từ chối thì phòng vẫn hoạt động và không có nhật ký. */
  const refused = async (id: string, errorCode: string) => {
    const res = await stop(id);
    expect(res.status).toBe(409);
    expect(res.body).toMatchObject({ errorCode });
    expect(await isActive(id)).toBe(true);
    expect(await auditOf(id)).toEqual([]);
  };
  const actor = () => ({ hotelId: hotelA, staffId: ids.LT });
  const walkIn = async (roomId: string, minutes: number) => {
    const res = await post('LT', '/bookings/walk-in', {
      roomId,
      stayType: 'hour',
      endsAt: new Date(Date.now() + minutes * 60_000).toISOString(),
    });
    expect(res.status).toBe(201);
    return (res.body as { bookingRoomId: string }).bookingRoomId;
  };
  const withCleaning = async (
    cleaningMinutes: number,
    work: () => Promise<void>,
  ) => {
    const { rows } = await pool.query<{ cleaning_minutes: number }>(
      'SELECT cleaning_minutes FROM hotels WHERE id = $1',
      [hotelA],
    );
    const set = (minutes: number) =>
      pool.query('UPDATE hotels SET cleaning_minutes = $2 WHERE id = $1', [
        hotelA,
        minutes,
      ]);
    await set(cleaningMinutes);
    try {
      await work();
    } finally {
      await set(rows[0].cleaning_minutes);
    }
  };
  const withoutCleaning = (work: () => Promise<void>) => withCleaning(0, work);

  it('ngừng rồi bật lại: tồn phòng theo số phòng đang hoạt động, gọi lại không ghi thêm', async () => {
    const { type, rooms } = await typeWithRooms('NG', 2);
    await hold(type);
    const view = { id: rooms[1], roomTypeId: type, code: 'NG2' };
    for (const who of ['QL', 'CHU']) {
      const res = await setActive(who, rooms[1], { isActive: false });
      expect(res.status).toBe(200);
      expect(res.body).toEqual({ ...view, isActive: false });
    }
    expect(await stock(type)).toEqual([{ total_rooms: 1, held: 1 }]);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    // Block chưa có dòng tồn phòng cũng chỉ bán được một phòng.
    await hold(type, '20:00', '21:00');
    await expect(hold(type, '20:00', '21:00')).rejects.toMatchObject({
      status: 409,
    });

    for (let i = 0; i < 2; i++) {
      const res = await start(rooms[1]).expect(200);
      expect(res.body).toEqual({ ...view, isActive: true });
    }
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    const details = { code: 'NG2', roomTypeId: type };
    expect(await auditOf(rooms[1])).toEqual([
      { action: 'room.deactivated', actor_id: ids.QL, details },
      { action: 'room.activated', actor_id: ids.CHU, details },
    ]);
  });

  it('phân quyền, khách sạn khác 404, sai dạng 400', async () => {
    const { rooms } = await typeWithRooms('NGPQ', 1);
    const body = { isActive: false };
    for (const who of ['LT', 'KT'])
      await setActive(who, rooms[0], body).expect(403);
    await http().patch(`/hotel/rooms/${rooms[0]}`).send(body).expect(401);
    await setActive('CHUB', rooms[0], body).expect(404);
    await setActive('CHU', 'x', body).expect(400);
    for (const bad of [{}, { isActive: 'false' }, { ...body, hotelId: hotelB }])
      await setActive('CHU', rooms[0], bad).expect(400);
    expect(await isActive(rooms[0])).toBe(true);
    expect(await auditOf(rooms[0])).toEqual([]);
  });

  it('phòng đang có khách hoặc đã xếp cho đơn thì 409 room_in_use, dù hạng còn dư phòng', async () => {
    const { type, rooms } = await typeWithRooms('BAN', 3);
    await walkIn(rooms[0], 90);
    await refused(rooms[0], 'room_in_use');

    const { bookingId } = await hold(type);
    await bookings.confirm(actor(), bookingId);
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1',
      [bookingId],
    );
    await post('LT', `/booking-rooms/${rows[0].id}/assign`, {
      roomId: rooms[1],
    }).expect(200);
    await refused(rooms[1], 'room_in_use');

    // Quầy chuyển đơn sang phòng khác thì ngừng được.
    await post('LT', `/booking-rooms/${rows[0].id}/assign`, {
      roomId: rooms[2],
    }).expect(200);
    await stop(rooms[1]).expect(200);
  });

  it('đơn tương lai chưa xếp phòng cần đủ phòng thì 409 room_needed_for_bookings', async () => {
    const { type, rooms } = await typeWithRooms('CAN', 2);
    const first = await hold(type);
    await bookings.confirm(actor(), first.bookingId);
    const second = await hold(type);
    for (const id of rooms) await refused(id, 'room_needed_for_bookings');
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 1 }]);

    await bookings.cancel(actor(), second.bookingId);
    await stop(rooms[0]).expect(200);
    await refused(rooms[1], 'room_needed_for_bookings');
  });

  it('đơn chỉ nằm trong block đang chạy cũng được tính', async () => {
    await withoutCleaning(async () => {
      const { type, rooms } = await typeWithRooms('NAY', 1);
      await bookings.hold(actor(), {
        channelCode: 'direct',
        rooms: [
          {
            roomTypeId: type,
            stayType: 'hour',
            startsAt: new Date(),
            endsAt: new Date(Date.now() + 60_000),
          },
        ],
      });
      await refused(rooms[0], 'room_needed_for_bookings');
    });
  });

  it('phòng vừa trả trong block đang chạy thì ngừng được, không tính chính lượt đã trả', async () => {
    await withoutCleaning(async () => {
      const { rooms } = await typeWithRooms('TRA', 2);
      await walkIn(rooms[1], 90);
      const stay = await walkIn(rooms[0], 90);
      await post('LT', `/booking-rooms/${stay}/check-out`, {}).expect(200);
      await stop(rooms[0]).expect(200);
    });
  });

  /** Khách quá giờ 2 tiếng ở `rooms[0]`, một chỗ giữ của hạng từ bây giờ. */
  const overstayWithHold = async (code: string) => {
    const { type, rooms } = await typeWithRooms(code, 2);
    // Giờ ra trong quá khứ thì service không cho tạo, ghi thẳng.
    const { rows } = await pool.query<{ id: string }>(
      `WITH b AS (
         INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
       )
       INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
         starts_at, ends_at)
       SELECT $1, id, $2, $3, 'hour', now() - interval '5 hours', now() - interval '2 hours'
       FROM b RETURNING id`,
      [hotelA, type, rooms[0]],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
      [rows[0].id],
    );
    await bookings.hold(actor(), {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId: type,
          stayType: 'hour',
          startsAt: new Date(Date.now() + 60_000),
          endsAt: new Date(Date.now() + 120 * 60_000),
        },
      ],
    });
    await refused(rooms[1], 'room_needed_for_bookings');
    await post('LT', `/booking-rooms/${rows[0].id}/check-out`, {}).expect(200);
    return rooms;
  };

  it('khách quá giờ chưa trả phòng: phòng trống còn lại phải giữ cho đơn kế tiếp', async () => {
    // Dọn 0 phút (mặc định): trả muộn thì phòng trống lại ngay, như trước câu 103.
    const rooms = await overstayWithHold('QUA');
    await stop(rooms[1]).expect(200);
  });

  it('dọn hơn 0 phút: phòng trả muộn còn bận tới lúc trả thật cộng phút dọn', async () => {
    await withCleaning(15, async () => {
      // Câu 103: A: phòng trả muộn bận tới hết block chứa lúc trả + 15 phút (gồm block đang
      // chạy), nên đơn kế tiếp vẫn cần phòng còn lại.
      const rooms = await overstayWithHold('QUADON');
      await refused(rooms[1], 'room_needed_for_bookings');
    });
  });

  it('chỗ giữ đã hết hạn mà chưa nhả thì không chặn', async () => {
    const { type, rooms } = await typeWithRooms('HETHAN', 1);
    const { bookingId } = await hold(type);
    await refused(rooms[0], 'room_needed_for_bookings');
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [bookingId],
    );
    await stop(rooms[0]).expect(200);
    const { rows } = await pool.query(
      'SELECT status FROM bookings WHERE id = $1',
      [bookingId],
    );
    expect(rows).toEqual([{ status: 'expired' }]);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
  });

  it('đua với giữ chỗ: không bao giờ bán nhiều hơn số phòng còn hoạt động', async () => {
    for (let round = 0; round < 8; round++) {
      const { type, rooms } = await typeWithRooms(`DN${round}X`, 3);
      const [stopped, held] = await Promise.all([
        Promise.all(rooms.map((id) => stop(id).then((r) => r.status))),
        Promise.allSettled(Array.from({ length: 5 }, () => hold(type))),
      ]);
      for (const status of stopped) expect([200, 409]).toContain(status);
      for (const r of held)
        if (r.status === 'rejected')
          expect(r.reason).toMatchObject({ status: 409 });
      const won = held.filter((r) => r.status === 'fulfilled').length;
      const left = 3 - stopped.filter((status) => status === 200).length;
      expect(won).toBeLessThanOrEqual(left);
      expect(await stock(type)).toEqual(
        won ? [{ total_rooms: left, held: won }] : [],
      );
      // Phần còn lại bán được đúng tới số phòng còn hoạt động.
      for (let i = won; i < left; i++) await hold(type);
      await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    }
  });

  it('đua với xếp phòng: không có đơn nào nằm ở phòng đã ngừng', async () => {
    for (let round = 0; round < 6; round++) {
      const { type, rooms } = await typeWithRooms(`DX${round}X`, 2);
      const { bookingId } = await hold(type);
      await bookings.confirm(actor(), bookingId);
      const { rows } = await pool.query<{ id: string }>(
        'SELECT id FROM booking_rooms WHERE booking_id = $1',
        [bookingId],
      );
      const statuses = await Promise.all([
        stop(rooms[0]).then((r) => r.status),
        post('LT', `/booking-rooms/${rows[0].id}/assign`, {
          roomId: rooms[0],
        }).then((r) => r.status),
      ]);
      expect(statuses.sort((a, b) => a - b)).toEqual([200, 409]);
    }
  });

  it('ngừng cùng lúc với khoá bán app: cùng thứ tự khoá, không deadlock', async () => {
    const { type, rooms } = await typeWithRooms('KHOA', 2);
    const blocker = await pool.connect();
    try {
      await blocker.query('BEGIN');
      await blocker.query(
        'SELECT 1 FROM room_types WHERE id = $1 FOR NO KEY UPDATE',
        [type],
      );
      const lock = http()
        .put(`/room-locks/${rooms[0]}`)
        .set('Authorization', `Bearer ${tokens.CHU}`)
        .then((r) => r.status);
      const stopped = stop(rooms[0]).then((r) => r.status);
      await new Promise((resolve) => setTimeout(resolve, 300));
      // Cả hai đang chờ khoá hạng; không bên nào được cầm sẵn khoá dòng phòng.
      await blocker.query(
        'SELECT 1 FROM rooms WHERE id = $1 FOR NO KEY UPDATE NOWAIT',
        [rooms[0]],
      );
      await blocker.query('COMMIT');
      expect(await Promise.all([lock, stopped])).toEqual([200, 200]);
    } finally {
      await blocker.query('ROLLBACK');
      blocker.release();
    }
    // Phòng vừa khoá vừa ngừng chỉ bị trừ một lần.
    const { rows } = await pool.query(
      'SELECT locked_free_rooms($1, $2, NULL) AS n',
      [type, at('14:00')],
    );
    expect(rows).toEqual([{ n: 0 }]);
  });

  /** Giữ chỗ từ bây giờ, dài `minutes` phút. */
  const holdNow = (type: string, minutes: number) =>
    bookings.hold(actor(), {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId: type,
          stayType: 'hour',
          startsAt: new Date(),
          endsAt: new Date(Date.now() + minutes * 60_000),
        },
      ],
    });
  /**
   * Từ block đang chạy, tổng phòng = phòng hoạt động + phòng thôi bán mà lượt cũ còn chiếm
   * block. Trả về số dòng lệch (phải rỗng).
   */
  const wrongTotals = async (type: string) =>
    (
      await pool.query(
        `SELECT a.block_start, a.total_rooms, x.expected
         FROM room_availability a
         CROSS JOIN LATERAL (
           SELECT (SELECT count(*) FROM rooms r WHERE r.room_type_id = $1 AND r.is_active)
             + (SELECT count(*) FROM room_block_usage u JOIN rooms r ON r.id = u.room_id
                WHERE u.room_type_id = $1 AND u.block_start = a.block_start
                  AND NOT (r.is_active AND r.room_type_id = $1)) AS expected
         ) x
         WHERE a.room_type_id = $1 AND a.total_rooms <> x.expected
           AND a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)`,
        [type],
      )
    ).rows;
  /** Khách vào rồi trả ngay, phòng còn bận hết phút dọn. Trả id lượt ở. */
  const usedAndLeft = async (roomId: string) => {
    const stay = await walkIn(roomId, 90);
    await post('LT', `/booking-rooms/${stay}/check-out`, {}).expect(200);
    return stay;
  };
  it('ngừng phòng trống khi phòng kia có khách: block đang chạy hết chỗ ngay, không bán vượt', async () => {
    await withoutCleaning(async () => {
      const { type, rooms } = await typeWithRooms('CHAY', 2);
      // Khách phòng 2 sắp ra, chỉ chiếm block đang chạy.
      await walkIn(rooms[1], 1);
      await stop(rooms[0]).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
      await expect(holdNow(type, 114)).rejects.toMatchObject({ status: 409 });

      // Bật lại, rồi ngừng bật thêm lần nữa: bán đúng một phòng, không cộng dư.
      await start(rooms[0]).expect(200);
      await stop(rooms[0]).expect(200);
      await start(rooms[0]).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
      await holdNow(type, 114);
      await expect(holdNow(type, 114)).rejects.toMatchObject({ status: 409 });
      await refusedAgain(rooms[0]);
    });
  });
  /** Như `refused` nhưng phòng đã có nhật ký từ trước. */
  const refusedAgain = async (id: string) => {
    const res = await stop(id).expect(409);
    expect(res.body).toMatchObject({ errorCode: 'room_needed_for_bookings' });
    expect(await isActive(id)).toBe(true);
  };

  it('phòng đang dọn: ngừng được dù phòng kia đã có đơn, và không bán thêm chỗ nào', async () => {
    await withCleaning(60, async () => {
      const { type, rooms } = await typeWithRooms('DON', 2);
      await usedAndLeft(rooms[0]);
      await holdNow(type, 120);
      await stop(rooms[0]).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
      await expect(holdNow(type, 120)).rejects.toMatchObject({ status: 409 });
      await start(rooms[0]).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
      await expect(holdNow(type, 120)).rejects.toMatchObject({ status: 409 });
    });
  });

  it('phòng đang dọn đã ngừng: phòng trống còn lại vẫn bán được đúng một lần', async () => {
    await withCleaning(60, async () => {
      const { type, rooms } = await typeWithRooms('DOT', 2);
      await usedAndLeft(rooms[0]);
      await stop(rooms[0]).expect(200);
      await holdNow(type, 120);
      await expect(holdNow(type, 120)).rejects.toMatchObject({ status: 409 });
      expect(await wrongTotals(type)).toEqual([]);
    });
  });

  it('khoảng chiếm của phòng đã ngừng co lại hoặc dài ra thì tổng phòng đi theo', async () => {
    await withCleaning(60, async () => {
      const { type, rooms } = await typeWithRooms('CO', 2);
      const stay = await usedAndLeft(rooms[0]);
      await stop(rooms[0]).expect(200);
      const cleaning = (minutes: number) =>
        pool.query(
          'UPDATE booking_rooms SET cleaning_minutes = $2 WHERE id = $1',
          [stay, minutes],
        );
      await cleaning(0);
      expect(await wrongTotals(type)).toEqual([]);
      // Dài hơn lúc đầu: có cả block chưa có dòng tồn phòng.
      await cleaning(300);
      expect(await wrongTotals(type)).toEqual([]);
      await holdNow(type, 120);
      await expect(holdNow(type, 120)).rejects.toMatchObject({ status: 409 });
    });
  });

  it('đổi hạng phòng đã có lượt (sửa thẳng database) thì database chặn, tồn phòng giữ nguyên', async () => {
    await withCleaning(60, async () => {
      const from = await typeWithRooms('HC', 2);
      const to = await typeWithRooms('HM', 1);
      await usedAndLeft(from.rooms[0]);
      await holdNow(from.type, 120);
      await holdNow(to.type, 120);
      await expect(
        pool.query('UPDATE rooms SET room_type_id = $2 WHERE id = $1', [
          from.rooms[0],
          to.type,
        ]),
      ).rejects.toMatchObject({ constraint: 'rooms_type_has_stays' });
      expect(await wrongTotals(from.type)).toEqual([]);
      expect(await wrongTotals(to.type)).toEqual([]);
      // Phòng đang dọn không được bán cho hạng mới.
      await expect(holdNow(to.type, 120)).rejects.toMatchObject({
        status: 409,
      });
    });
  });

  it('sửa giờ ra lượt cũ của phòng đã ngừng vào block đã qua: không báo hết phòng oan', async () => {
    await withCleaning(60, async () => {
      const { type, rooms } = await typeWithRooms('GIOCU', 2);
      const [a, b] = rooms;
      const { rows: now } = await pool.query<{ base: Date }>(
        `SELECT date_bin('30 minutes', now(), 'epoch'::timestamptz) AS base`,
      );
      const h = (hours: number) =>
        new Date(now[0].base.getTime() + hours * 3_600_000);
      // Giờ trong quá khứ thì service không cho tạo, ghi thẳng. Kênh walk_in không đối soát.
      const stayIn = async (roomId: string, from: Date, to: Date) => {
        const { rows } = await pool.query<{ id: string }>(
          `WITH bk AS (
             INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'walk_in') RETURNING id
           )
           INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
             starts_at, ends_at)
           SELECT $1, id, $2, $3, 'hour', $4, $5 FROM bk RETURNING id`,
          [hotelA, type, roomId, from, to],
        );
        await pool.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at
           WHERE id = $1`,
          [rows[0].id],
        );
        return rows[0].id;
      };
      // B có khách suốt. A hẹn ra -4h, thực trả -2h: phòng chỉ bị chiếm tới giờ hẹn + dọn (-3h).
      await stayIn(b, h(-6), h(6));
      const stay = await stayIn(a, h(-6), h(-4));
      await pool.query(
        `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
        [stay, h(-2)],
      );
      await stop(a).expect(200);
      // Ngừng A lúc -2h + 5 phút thì các block từ -2h lúc đó còn ở tương lai, nên bị trừ A.
      // Không lùi được giờ của database, nên ghi thẳng kết quả trigger đã để lại.
      const past = await pool.query(
        `UPDATE room_availability SET total_rooms = 1
         WHERE room_type_id = $1 AND block_start >= $2 AND block_start < $3
         RETURNING booked`,
        [type, h(-2), h(0)],
      );
      expect(past.rows).toEqual(Array(4).fill({ booked: 1 }));

      // Sửa giờ ra về giờ trả thật: lượt A chiếm thêm block -2h và -1h30 (dọn tới -1h).
      const res = await post('LT', `/booking-rooms/${stay}/amend`, {
        reason: 'Khach tra muon',
        endsAt: h(-2).toISOString(),
      });
      expect(res.status).toBe(200);
      const { rows } = await pool.query<{
        total_rooms: number;
        booked: number;
      }>(
        `SELECT total_rooms, booked FROM room_availability
         WHERE room_type_id = $1 AND block_start >= $2 AND block_start < $3
         ORDER BY block_start`,
        [type, h(-2), h(0)],
      );
      expect(rows).toEqual([
        { total_rooms: 2, booked: 2 },
        { total_rooms: 2, booked: 2 },
        { total_rooms: 1, booked: 1 },
        { total_rooms: 1, booked: 1 },
      ]);
      // Từ block đang chạy không nới: chỉ còn B, đã có khách.
      expect(await wrongTotals(type)).toEqual([]);
      await expect(holdNow(type, 60)).rejects.toMatchObject({ status: 409 });

      // Co lại như cũ: block đã qua giữ tổng (lịch sử), không vi phạm CHECK.
      await post('LT', `/booking-rooms/${stay}/amend`, {
        reason: 'Sua lai',
        endsAt: h(-4).toISOString(),
      }).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
    });
  });

  it('ngừng rồi bật lại phòng, sau đó sửa giờ ra lượt cũ vào block đã qua: không báo hết phòng oan', async () => {
    await withCleaning(60, async () => {
      const { type, rooms } = await typeWithRooms('GIOBAT', 2);
      const [a, b] = rooms;
      const { rows: now } = await pool.query<{ base: Date }>(
        `SELECT date_bin('30 minutes', now(), 'epoch'::timestamptz) AS base`,
      );
      const h = (hours: number) =>
        new Date(now[0].base.getTime() + hours * 3_600_000);
      const stayIn = async (roomId: string, from: Date, to: Date) => {
        const { rows } = await pool.query<{ id: string }>(
          `WITH bk AS (
             INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'walk_in') RETURNING id
           )
           INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
             starts_at, ends_at)
           SELECT $1, id, $2, $3, 'hour', $4, $5 FROM bk RETURNING id`,
          [hotelA, type, roomId, from, to],
        );
        await pool.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at
           WHERE id = $1`,
          [rows[0].id],
        );
        return rows[0].id;
      };
      await stayIn(b, h(-6), h(6));
      const stay = await stayIn(a, h(-6), h(-4));
      await pool.query(
        `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
        [stay, h(-2)],
      );
      // Ngừng A lúc -2h + 5 phút (ghi thẳng tổng trigger để lại), bật lại lúc -10 phút: tổng chỉ
      // được tính lại từ block đang chạy, các block đã qua giữ tổng 1.
      await stop(a).expect(200);
      await pool.query(
        `UPDATE room_availability SET total_rooms = 1
         WHERE room_type_id = $1 AND block_start >= $2 AND block_start < $3`,
        [type, h(-2), h(0)],
      );
      await start(a).expect(200);
      expect(await wrongTotals(type)).toEqual([]);

      const res = await post('LT', `/booking-rooms/${stay}/amend`, {
        reason: 'Khach tra muon',
        endsAt: h(-2).toISOString(),
      });
      expect(res.status).toBe(200);
      const { rows } = await pool.query<{
        total_rooms: number;
        booked: number;
      }>(
        `SELECT total_rooms, booked FROM room_availability
         WHERE room_type_id = $1 AND block_start >= $2 AND block_start < $3
         ORDER BY block_start`,
        [type, h(-2), h(0)],
      );
      // Nới vừa đủ, không dư chỗ.
      expect(rows).toEqual([
        { total_rooms: 2, booked: 2 },
        { total_rooms: 2, booked: 2 },
        { total_rooms: 1, booked: 1 },
        { total_rooms: 1, booked: 1 },
      ]);
      // Từ block đang chạy không đổi: A trống nên bán đúng một lần.
      expect(await wrongTotals(type)).toEqual([]);
      await holdNow(type, 60);
      await expect(holdNow(type, 60)).rejects.toMatchObject({ status: 409 });

      await post('LT', `/booking-rooms/${stay}/amend`, {
        reason: 'Sua lai',
        endsAt: h(-4).toISOString(),
      }).expect(200);
      expect(await wrongTotals(type)).toEqual([]);
    });
  });

  it('đua ngừng phòng với khách vào thẳng cùng phòng: chỉ một bên thắng', async () => {
    for (let round = 0; round < 6; round++) {
      const { type, rooms } = await typeWithRooms(`DW${round}X`, 2);
      const [stopped, walked] = await Promise.all([
        stop(rooms[0]),
        post('LT', '/bookings/walk-in', {
          roomId: rooms[0],
          stayType: 'hour',
          endsAt: new Date(Date.now() + 90 * 60_000).toISOString(),
        }),
      ]);
      if (stopped.status === 200) {
        expect(walked.status).toBe(409);
      } else {
        expect(stopped.status).toBe(409);
        expect(stopped.body).toMatchObject({ errorCode: 'room_in_use' });
        expect(walked.status).toBe(201);
      }
      const { rows } = await pool.query(
        `SELECT br.id FROM booking_rooms br JOIN rooms r ON r.id = br.room_id
         WHERE br.room_id = $1 AND NOT r.is_active AND br.counted_as IS NOT NULL`,
        [rooms[0]],
      );
      expect(rows).toEqual([]);
      expect(await wrongTotals(type)).toEqual([]);
    }
  });

  describe('sửa mã và đổi hạng', () => {
    const edit = (id: string, body: object, who = 'CHU') =>
      setActive(who, id, body);
    const roomRow = async (id: string) =>
      (
        await pool.query<{
          code: string;
          room_type_id: string;
          is_active: boolean;
        }>('SELECT code, room_type_id, is_active FROM rooms WHERE id = $1', [
          id,
        ])
      ).rows[0];
    const editAudit = async (id: string) =>
      (
        await pool.query<{ action: string; actor_id: string; details: object }>(
          `SELECT action, actor_id, details FROM audit_log
           WHERE target_id = $1 AND action IN ('room.code_updated', 'room.type_changed')
           ORDER BY id`,
          [id],
        )
      ).rows;
    const typeCode = async (id: string) =>
      (
        await pool.query<{ code: string }>(
          'SELECT code FROM room_types WHERE id = $1',
          [id],
        )
      ).rows[0].code;

    it('sửa mã: viết hoa, ghi nhật ký cũ và mới, trùng mã 409 kể cả phòng đang ngừng', async () => {
      const { type, rooms } = await typeWithRooms('MA', 3);
      await stop(rooms[2]).expect(200);
      const res = await edit(rooms[0], { code: ' ma-101 ' }, 'QL').expect(200);
      expect(res.body).toEqual({
        id: rooms[0],
        roomTypeId: type,
        code: 'MA-101',
        isActive: true,
      });
      // Gửi lại mã đang có: không ghi gì.
      await edit(rooms[0], { code: 'MA-101' }).expect(200);
      expect(await editAudit(rooms[0])).toEqual([
        {
          action: 'room.code_updated',
          actor_id: ids.QL,
          details: { codeFrom: 'MA1', codeTo: 'MA-101', roomTypeId: type },
        },
      ]);
      for (const taken of ['MA2', 'ma3']) {
        const conflict = await edit(rooms[0], { code: taken }).expect(409);
        expect(conflict.body).toMatchObject({ errorCode: 'room_code_taken' });
      }
      expect((await roomRow(rooms[0])).code).toBe('MA-101');
      expect(await editAudit(rooms[0])).toHaveLength(1);
      // Khách sạn khác dùng lại mã được.
      const other = await post('CHUB', '/hotel/room-types', {
        code: 'MAB',
        name: 'MAB',
      }).expect(201);
      await post('CHUB', '/hotel/rooms', {
        roomTypeId: (other.body as { id: string }).id,
        code: 'MA-101',
      }).expect(201);
    });

    it('phân quyền, khách sạn khác 404, sai dạng 400', async () => {
      const { rooms } = await typeWithRooms('MAPQ', 1);
      const other = await newType('MAPQ2');
      for (const body of [{ code: 'X1' }, { roomTypeId: other }]) {
        for (const who of ['LT', 'KT'])
          await edit(rooms[0], body, who).expect(403);
        await edit(rooms[0], body, 'CHUB').expect(404);
      }
      for (const bad of [
        { code: '' },
        { code: 'A B' },
        { code: 'Á1' },
        { code: 'A'.repeat(17) },
        { roomTypeId: 'x' },
      ])
        await edit(rooms[0], bad).expect(400);
      // Hạng của khách sạn khác thì 404.
      const typeB = await post('CHUB', '/hotel/room-types', {
        code: 'MAPQB',
        name: 'MAPQB',
      }).expect(201);
      await edit(rooms[0], {
        roomTypeId: (typeB.body as { id: string }).id,
      }).expect(404);
      expect(await roomRow(rooms[0])).toEqual({
        code: 'MAPQ1',
        room_type_id: expect.any(String) as string,
        is_active: true,
      });
      expect(await editAudit(rooms[0])).toEqual([]);
    });

    it('đổi hạng phòng chưa từng có lượt: tổng phòng hai hạng đi theo, không bán vượt', async () => {
      const from = await typeWithRooms('DH', 2);
      const to = await typeWithRooms('DHM', 1);
      await hold(from.type);
      await hold(to.type);
      const res = await edit(from.rooms[1], { roomTypeId: to.type }).expect(
        200,
      );
      expect(res.body).toEqual({
        id: from.rooms[1],
        roomTypeId: to.type,
        code: 'DH2',
        isActive: true,
      });
      expect(await stock(from.type)).toEqual([{ total_rooms: 1, held: 1 }]);
      expect(await stock(to.type)).toEqual([{ total_rooms: 2, held: 1 }]);
      expect(await wrongTotals(from.type)).toEqual([]);
      expect(await wrongTotals(to.type)).toEqual([]);
      await expect(hold(from.type)).rejects.toMatchObject({ status: 409 });
      await hold(to.type);
      await expect(hold(to.type)).rejects.toMatchObject({ status: 409 });
      // Đổi về hạng đang có: không ghi gì.
      await edit(from.rooms[1], { roomTypeId: to.type }).expect(200);
      expect(await editAudit(from.rooms[1])).toEqual([
        {
          action: 'room.type_changed',
          actor_id: ids.CHU,
          details: {
            code: 'DH2',
            roomTypeIdFrom: from.type,
            roomTypeIdTo: to.type,
            roomTypeCodeFrom: await typeCode(from.type),
            roomTypeCodeTo: 'DHM',
          },
        },
      ]);
    });

    it('sửa mã và đổi hạng cùng lúc, phòng đang ngừng cũng đổi được', async () => {
      const from = await typeWithRooms('CL', 2);
      const to = await newType('CLM');
      await stop(from.rooms[1]).expect(200);
      await hold(from.type);
      await edit(from.rooms[1], { code: 'CL-9', roomTypeId: to }).expect(200);
      expect(await roomRow(from.rooms[1])).toEqual({
        code: 'CL-9',
        room_type_id: to,
        is_active: false,
      });
      expect(await stock(from.type)).toEqual([{ total_rooms: 1, held: 1 }]);
      // Phòng ngừng không bán ở hạng mới.
      await expect(hold(to)).rejects.toMatchObject({ status: 409 });
      expect((await editAudit(from.rooms[1])).map((r) => r.action)).toEqual([
        'room.code_updated',
        'room.type_changed',
      ]);
      // Bật lại ở hạng mới thì bán được ở hạng mới.
      await start(from.rooms[1]).expect(200);
      await hold(to);
    });

    /** Bị từ chối đổi hạng thì phòng giữ nguyên hạng, không có nhật ký. */
    const typeRefused = async (id: string, to: string, errorCode: string) => {
      const before = await roomRow(id);
      const res = await edit(id, { roomTypeId: to, code: 'DOIMA' });
      expect(res.status).toBe(409);
      expect(res.body).toMatchObject({ errorCode });
      expect(await roomRow(id)).toEqual(before);
      expect(await editAudit(id)).toEqual([]);
    };

    it('hạng cũ không đủ phòng cho đơn đã nhận hoặc chỗ đang giữ thì 409 room_needed_for_bookings', async () => {
      const from = await typeWithRooms('THIEU', 2);
      const to = await newType('THIEUM');
      const first = await hold(from.type);
      await bookings.confirm(actor(), first.bookingId);
      const second = await hold(from.type);
      await typeRefused(from.rooms[0], to, 'room_needed_for_bookings');
      expect(await stock(from.type)).toEqual([{ total_rooms: 2, held: 1 }]);
      await bookings.cancel(actor(), second.bookingId);
      await edit(from.rooms[0], { roomTypeId: to }).expect(200);
      await typeRefused(from.rooms[1], to, 'room_needed_for_bookings');
    });

    it('chỗ giữ đã hết hạn mà chưa nhả thì không chặn đổi hạng', async () => {
      const from = await typeWithRooms('DHHH', 1);
      const to = await newType('DHHHM');
      const { bookingId } = await hold(from.type);
      await typeRefused(from.rooms[0], to, 'room_needed_for_bookings');
      await pool.query(
        `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
        [bookingId],
      );
      await edit(from.rooms[0], { roomTypeId: to }).expect(200);
      const { rows } = await pool.query(
        'SELECT status FROM bookings WHERE id = $1',
        [bookingId],
      );
      expect(rows).toEqual([{ status: 'expired' }]);
      await expect(hold(from.type)).rejects.toMatchObject({ status: 409 });
      await hold(to);
    });

    it('khách quá giờ chưa trả: hạng cũ còn cần phòng thì không đổi được', async () => {
      const from = await typeWithRooms('QG', 2);
      const to = await newType('QGM');
      // Giờ ra trong quá khứ thì service không cho tạo, ghi thẳng.
      const { rows } = await pool.query<{ id: string }>(
        `WITH b AS (
           INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
         )
         INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
           starts_at, ends_at)
         SELECT $1, id, $2, $3, 'hour', now() - interval '5 hours', now() - interval '2 hours'
         FROM b RETURNING id`,
        [hotelA, from.type, from.rooms[0]],
      );
      await pool.query(
        `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
        [rows[0].id],
      );
      await bookings.hold(actor(), {
        channelCode: 'direct',
        rooms: [
          {
            roomTypeId: from.type,
            stayType: 'hour',
            startsAt: new Date(Date.now() + 60_000),
            endsAt: new Date(Date.now() + 120 * 60_000),
          },
        ],
      });
      await typeRefused(from.rooms[1], to, 'room_needed_for_bookings');
    });

    it('phòng đã từng có lượt (đang ở, đã trả, đang dọn) thì 409 room_has_stays, dù hạng cũ dư phòng', async () => {
      await withCleaning(60, async () => {
        const from = await typeWithRooms('COLUOT', 3);
        const to = await newType('COLUOTM');
        await walkIn(from.rooms[0], 90);
        await typeRefused(from.rooms[0], to, 'room_has_stays');
        await usedAndLeft(from.rooms[1]);
        await typeRefused(from.rooms[1], to, 'room_has_stays');
        // Đã trả từ lâu, hết phút dọn, vẫn là lịch sử của hạng cũ.
        await pool.query(
          `UPDATE booking_rooms SET cleaning_minutes = 0 WHERE room_id = $1`,
          [from.rooms[1]],
        );
        await typeRefused(from.rooms[1], to, 'room_has_stays');
        // Sửa mã vẫn được.
        await edit(from.rooms[1], { code: 'CO-LUOT-2B' }).expect(200);
        expect(await wrongTotals(from.type)).toEqual([]);
        expect(await wrongTotals(to)).toEqual([]);
      });
    });

    it('phòng đang khoá bán app thì 409 room_locked; mở khoá rồi đổi được', async () => {
      const from = await typeWithRooms('KHD', 2);
      const to = await newType('KHDM');
      const lock = (method: 'put' | 'delete') =>
        http()
          [method](`/room-locks/${from.rooms[0]}`)
          .set('Authorization', `Bearer ${tokens.CHU}`)
          .send({})
          .expect(200);
      await lock('put');
      await typeRefused(from.rooms[0], to, 'room_locked');
      await lock('delete');
      await edit(from.rooms[0], { roomTypeId: to }).expect(200);
      await expect(
        pool
          .query('INSERT INTO room_locks (room_id, hotel_id) VALUES ($1, $2)', [
            from.rooms[1],
            hotelA,
          ])
          .then(() =>
            pool.query('UPDATE rooms SET room_type_id = $2 WHERE id = $1', [
              from.rooms[1],
              to,
            ]),
          ),
      ).rejects.toMatchObject({ constraint: 'rooms_type_locked' });
    });

    it('đua đổi hạng với giữ chỗ hạng cũ: không bao giờ bán vượt', async () => {
      for (let round = 0; round < 8; round++) {
        const from = await typeWithRooms(`DG${round}X`, 2);
        const to = await newType(`DG${round}M`);
        await hold(from.type);
        const [moved, held] = await Promise.all([
          edit(from.rooms[1], { roomTypeId: to }).then((r) => r.status),
          hold(from.type).then(
            () => 'ok',
            (e: { status?: number }) => e.status,
          ),
        ]);
        if (moved === 200) {
          expect(held).toBe(409);
          expect(await stock(from.type)).toEqual([{ total_rooms: 1, held: 1 }]);
        } else {
          expect(moved).toBe(409);
          expect(held).toBe('ok');
          expect(await stock(from.type)).toEqual([{ total_rooms: 2, held: 2 }]);
        }
        expect(await wrongTotals(from.type)).toEqual([]);
        expect(await wrongTotals(to)).toEqual([]);
      }
    });

    it('đua đổi hạng với khách vào thẳng cùng phòng: không deadlock, tồn phòng theo hạng thật của phòng', async () => {
      for (let round = 0; round < 6; round++) {
        const from = await typeWithRooms(`DV${round}X`, 2);
        const to = await newType(`DV${round}M`);
        const [moved, walked] = await Promise.all([
          edit(from.rooms[0], { roomTypeId: to }),
          post('LT', '/bookings/walk-in', {
            roomId: from.rooms[0],
            stayType: 'hour',
            endsAt: new Date(Date.now() + 90 * 60_000).toISOString(),
          }),
        ]);
        // Đổi hạng commit trước lúc khách vào thẳng còn chờ khoá thì quầy được báo thử lại
        // (room_changed); ngược lại thì phòng đã có lượt nên không đổi hạng được.
        if (walked.status === 409) {
          expect(walked.body).toMatchObject({ errorCode: 'room_changed' });
          expect(moved.status).toBe(200);
        } else {
          expect(walked.status).toBe(201);
          expect([200, 409]).toContain(moved.status);
          if (moved.status === 409)
            expect(moved.body).toMatchObject({ errorCode: 'room_has_stays' });
        }
        // Mọi block lượt này chiếm đều tính vào hạng hiện tại của phòng.
        const { rows } = await pool.query(
          `SELECT u.block_start FROM room_block_usage u JOIN rooms r ON r.id = u.room_id
           WHERE u.room_id = $1 AND u.room_type_id <> r.room_type_id`,
          [from.rooms[0]],
        );
        expect(rows).toEqual([]);
        expect(await wrongTotals(from.type)).toEqual([]);
        expect(await wrongTotals(to)).toEqual([]);
      }
    });
  });
});
