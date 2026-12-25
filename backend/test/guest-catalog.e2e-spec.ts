import { DEFAULT_BOOKING_RULES } from '../src/hotel/booking-rules.js';
import { randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

interface Listing {
  id: string;
  name: string;
  areaId: string;
  areaName: string;
  distanceKm: null;
  stayTypes: string[];
  rules: { maxHours: number; bookableDays: number; dayLastStartHour: number };
  fromPriceVnd: number | null;
  roomsLeft: number;
}
interface Offer {
  roomTypeId: string;
  name: string;
  description: string;
  amenities: string[];
  roomsLeft: number;
  priceVnd: number | null;
}
interface Hotel {
  id: string;
  /** id hạng theo mã hạng. */
  types: Record<string, string>;
}

const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
const areas: Record<string, string> = {};
/** Còn phòng, Quận 1. */
let beta: Hotel;
/** Hết phòng sau khi giữ chỗ, Quận 1. */
let alpha: Hotel;
/** Quận 3. */
let delta: Hotel;
/** Không đủ điều kiện nhận đặt. */
let hidden: Hotel[];

let calls = 0;
const newIp = () => `10.1.${Math.floor(++calls / 250)}.${calls % 250}`;
const newDevice = () => randomBytes(32).toString('base64url');

const HALF_HOUR = 30 * 60_000;
const HOUR = 2 * HALF_HOUR;
const DAY = 24 * HOUR;
// Bước 30 phút đầu tiên cách bây giờ ít nhất 1 giờ.
const firstStart = Math.ceil(Date.now() / HALF_HOUR + 2) * HALF_HOUR;
const hourWindow = {
  stayType: 'hour',
  startsAt: new Date(firstStart).toISOString(),
  endsAt: new Date(firstStart + 2 * HOUR).toISOString(),
};
// Qua đêm mai theo giờ Việt Nam (UTC+7): 22:00 tới 12:00 hôm sau.
const VN = 7 * HOUR;
const today = Math.floor((Date.now() + VN) / DAY) * DAY - VN;
const nightWindow = {
  stayType: 'night',
  startsAt: new Date(today + DAY + 22 * HOUR).toISOString(),
  endsAt: new Date(today + 2 * DAY + 12 * HOUR).toISOString(),
};

const get = (path: string, query: object = {}, ip = newIp()) =>
  request(app.getHttpServer())
    .get(path)
    .query(query)
    .set('x-forwarded-for', ip);
const search = async (areaId: string, window: object = hourWindow) =>
  (await get('/public/hotels', { areaId, ...window }).expect(200))
    .body as Listing[];
const offers = async (hotelId: string, window: object = hourWindow) =>
  (await get(`/public/hotels/${hotelId}/offers`, window).expect(200))
    .body as Offer[];
const left = async (hotel: Hotel, typeCode: string) =>
  (await offers(hotel.id)).find((o) => o.roomTypeId === hotel.types[typeCode])
    ?.roomsLeft;
const hold = async (hotel: Hotel, typeCode: string) => {
  const response = await request(app.getHttpServer())
    .post('/public/holds')
    .set('x-forwarded-for', newIp())
    .set('x-device-key', newDevice())
    .send({
      hotelId: hotel.id,
      roomTypeId: hotel.types[typeCode],
      ...hourWindow,
    })
    .expect(201);
  return (response.body as { holdId: string }).holdId;
};
const code = (response: request.Response) =>
  (response.body as { errorCode?: string }).errorCode;

async function addArea(name: string, sortOrder: number): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO areas (name, sort_order) VALUES ($1, $2) RETURNING id',
    [name, sortOrder],
  );
  return rows[0].id;
}

interface HotelSetup {
  name: string;
  area: string | null;
  code?: string | null;
  /** Vai trò nhân viên đang làm, [] = chưa có ai nhận đơn. */
  staff?: [role: string, active: boolean][];
  /** mã hạng -> danh sách [mã phòng, đang hoạt động]. */
  rooms: Record<string, [string, boolean][]>;
}

async function addHotel(setup: HotelSetup): Promise<Hotel> {
  const hotelCode =
    setup.code === undefined
      ? setup.name.replace(/[^A-Za-z]/g, '').toUpperCase()
      : setup.code;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code, area_id, cleaning_minutes)
     VALUES ($1, $2, $3, 15) RETURNING id`,
    [setup.name, hotelCode, setup.area],
  );
  const id = rows[0].id;
  let n = 0;
  for (const [role, active] of setup.staff ?? [['receptionist', true]]) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, is_active)
       VALUES ($1, $2, 'Nhan vien', $3, 'khong-dung', $4)`,
      [id, `NV${++n}`, role, active],
    );
  }
  const types: Record<string, string> = {};
  let order = 0;
  for (const [typeCode, rooms] of Object.entries(setup.rooms)) {
    const { rows: type } = await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name, sort_order)
       VALUES ($1, $2, $3, $4) RETURNING id`,
      [id, typeCode, `Hang ${typeCode}`, ++order],
    );
    types[typeCode] = type[0].id;
    for (const [roomCode, active] of rooms) {
      await pool.query(
        `INSERT INTO rooms (hotel_id, room_type_id, code, is_active)
         VALUES ($1, $2, $3, $4)`,
        [id, type[0].id, roomCode, active],
      );
    }
  }
  return { id, types };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  // Khách quá giờ giữ trước 2 giờ, để chạm tới khung giờ test (bắt đầu sau 1 giờ nữa).
  process.env.OVERSTAY_HOLD_MINUTES = '120';
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] }).compile()
  ).createNestApplication<INestApplication<App>>();
  // Giới hạn tần suất tính theo IP: mỗi lần gọi giả một IP, trừ test về giới hạn.
  app.getHttpAdapter().getInstance().set('trust proxy', true);
  await app.init();

  areas.q3 = await addArea('Quận 3', 2);
  areas.q1 = await addArea('Quận 1', 1);
  areas.bt = await addArea('Bình Thạnh', 3);
  areas.pn = await addArea('Phú Nhuận', 4);

  beta = await addHotel({
    name: 'KS Beta',
    area: areas.q1,
    rooms: {
      STANDARD: [
        ['102', true],
        ['202', true],
      ],
      DELUXE: [['101', true]],
      // Hạng chỉ có phòng ngừng hoạt động: không bán.
      VIP: [['901', false]],
    },
  });
  alpha = await addHotel({
    name: 'KS Alpha',
    area: areas.q1,
    staff: [['owner', true]],
    rooms: { STANDARD: [['102', true]] },
  });
  delta = await addHotel({
    name: 'KS Delta',
    area: areas.q3,
    staff: [['manager', true]],
    rooms: { STANDARD: [['102', true]] },
  });
  hidden = [
    // Chưa gán khu vực: chưa lên app.
    await addHotel({
      name: 'KS Chua Len App',
      area: null,
      rooms: { STANDARD: [['102', true]] },
    }),
    // Chỉ có kế toán và lễ tân đã nghỉ: không ai nhận đơn.
    await addHotel({
      name: 'KS Khong Ai Nhan',
      area: areas.bt,
      staff: [
        ['accountant', true],
        ['receptionist', false],
      ],
      rooms: { STANDARD: [['102', true]] },
    }),
    // Không có phòng đang hoạt động.
    await addHotel({
      name: 'KS Dong Cua',
      area: areas.bt,
      rooms: { STANDARD: [['102', false]] },
    }),
    // Chưa cấp mã khách sạn: nhân viên chưa đăng nhập được.
    await addHotel({
      name: 'KS Chua Co Ma',
      area: areas.pn,
      code: null,
      rooms: { STANDARD: [['102', true]] },
    }),
  ];
}, 60_000);

afterAll(async () => {
  delete process.env.OVERSTAY_HOLD_MINUTES;
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

describe('GET /public/areas', () => {
  it('chỉ có khu vực có khách sạn nhận đặt, theo thứ tự cài sẵn', async () => {
    const response = await get('/public/areas').expect(200);
    expect(response.headers['cache-control']).toBe('public, max-age=300');
    expect(response.body).toEqual([
      { id: areas.q1, name: 'Quận 1' },
      { id: areas.q3, name: 'Quận 3' },
    ]);
  });

  it('không cần đăng nhập hay mã máy', async () => {
    await request(app.getHttpServer()).get('/public/areas').expect(200);
  });
});

describe('GET /public/rules', () => {
  it('không cần đăng nhập, trả mức mặc định và cho lưu tạm 5 phút', async () => {
    const response = await get('/public/rules').expect(200);
    expect(response.body).toEqual(DEFAULT_BOOKING_RULES);
    expect(response.headers['cache-control']).toBe('public, max-age=300');
  });
});

describe('GET /public/hotels', () => {
  it('trả đúng các trường, không lộ dữ liệu nội bộ', async () => {
    const response = await get('/public/hotels', {
      areaId: areas.q1,
      ...hourWindow,
    }).expect(200);
    expect(response.headers['cache-control']).toBe('no-store');
    const listing = (response.body as Listing[]).find((h) => h.id === beta.id);
    expect(listing).toEqual({
      id: beta.id,
      name: 'KS Beta',
      areaId: areas.q1,
      areaName: 'Quận 1',
      distanceKm: null,
      address: null,
      lat: null,
      lng: null,
      phone: null,
      stayTypes: ['hour', 'night', 'day'],
      rules: { maxHours: 8, bookableDays: 3, dayLastStartHour: 27 },
      fromPriceVnd: null,
      // 2 Standard + 1 Deluxe; VIP chỉ có phòng ngừng hoạt động.
      roomsLeft: 3,
    });
  });

  it('trả địa chỉ, toạ độ và số điện thoại khách sạn khi đã nhập', async () => {
    const spot = {
      address: '1 Đường Mẫu, Quận 1',
      lat: 10.7725,
      lng: 106.6678,
      phone: '02800000011',
    };
    const update =
      'UPDATE hotels SET address = $2, lat = $3, lng = $4, phone = $5 WHERE id = $1';
    await pool.query(update, [
      beta.id,
      spot.address,
      spot.lat,
      spot.lng,
      spot.phone,
    ]);
    try {
      expect(
        (await search(areas.q1)).find((h) => h.id === beta.id),
      ).toMatchObject(spot);
    } finally {
      await pool.query(update, [beta.id, null, null, null, null]);
    }
  });

  it('còn phòng trước, hết phòng sau; khách sạn khu vực khác không lẫn vào', async () => {
    expect((await search(areas.q1)).map((h) => h.name)).toEqual([
      'KS Alpha',
      'KS Beta',
    ]);
    await hold(alpha, 'STANDARD');
    expect((await search(areas.q1)).map((h) => [h.name, h.roomsLeft])).toEqual([
      ['KS Beta', 3],
      ['KS Alpha', 0],
    ]);
    expect((await search(areas.q3)).map((h) => h.id)).toEqual([delta.id]);
  });

  it('khách sạn chưa đủ điều kiện nhận đặt thì không hiện', async () => {
    for (const area of [areas.bt, areas.pn, UNKNOWN]) {
      expect(await search(area)).toEqual([]);
    }
    const all = [...(await search(areas.q1)), ...(await search(areas.q3))];
    for (const hotel of hidden) {
      expect(all.map((h) => h.id)).not.toContain(hotel.id);
    }
  });

  it('tính cho khung qua đêm', async () => {
    const [listing] = await search(areas.q3, nightWindow);
    expect(listing.roomsLeft).toBe(1);
  });

  it('khung giờ app không cho đặt thì 400 invalid_window', async () => {
    const half = {
      ...hourWindow,
      endsAt: new Date(firstStart + HALF_HOUR).toISOString(),
    };
    const past = {
      stayType: 'hour',
      startsAt: new Date(firstStart - 3 * HOUR).toISOString(),
      endsAt: new Date(firstStart - 2 * HOUR).toISOString(),
    };
    const nightWithHourEnd = { ...nightWindow, endsAt: hourWindow.endsAt };
    for (const window of [half, past, nightWithHourEnd]) {
      const response = await get('/public/hotels', {
        areaId: areas.q1,
        ...window,
      }).expect(400);
      expect(code(response)).toBe('invalid_window');
    }
  });

  it('thiếu tham số hoặc giờ không kèm múi giờ thì 400', async () => {
    await get('/public/hotels', hourWindow).expect(400);
    await get('/public/hotels', {
      ...hourWindow,
      areaId: areas.q1,
      startsAt: '2026-12-20T14:00:00',
    }).expect(400);
    await get('/public/hotels', {
      ...hourWindow,
      areaId: 'khong-phai-uuid',
    }).expect(400);
    await get('/public/hotels', {
      ...hourWindow,
      areaId: areas.q1,
      stayType: 'week',
    }).expect(400);
  });
});

describe('GET /public/hotels/:id/offers', () => {
  it('trả các hạng đang bán, mô tả và tiện ích rỗng, giá null', async () => {
    const response = await get(
      `/public/hotels/${beta.id}/offers`,
      hourWindow,
    ).expect(200);
    expect(response.headers['cache-control']).toBe('no-store');
    expect(response.body).toEqual([
      {
        roomTypeId: beta.types.STANDARD,
        name: 'Hang STANDARD',
        description: '',
        amenities: [],
        roomsLeft: 2,
        priceVnd: null,
      },
      {
        roomTypeId: beta.types.DELUXE,
        name: 'Hang DELUXE',
        description: '',
        amenities: [],
        roomsLeft: 1,
        priceVnd: null,
      },
    ]);
  });

  it('trả mô tả và tiện ích khách sạn đã nhập', async () => {
    const set = (description: string, amenities: string[]) =>
      pool.query(
        'UPDATE room_types SET description = $2, amenities = $3 WHERE id = $1',
        [beta.types.STANDARD, description, amenities],
      );
    await set('Phòng yên tĩnh', ['Wi-Fi', 'Ghế dài']);
    try {
      const response = await get(
        `/public/hotels/${beta.id}/offers`,
        hourWindow,
      ).expect(200);
      expect((response.body as object[])[0]).toMatchObject({
        description: 'Phòng yên tĩnh',
        amenities: ['Wi-Fi', 'Ghế dài'],
      });
    } finally {
      await set('', []);
    }
  });

  it('khách sạn không nhận đặt hoặc không có thì 404', async () => {
    for (const id of [...hidden.map((h) => h.id), UNKNOWN]) {
      const response = await get(`/public/hotels/${id}/offers`, hourWindow);
      expect(response.status).toBe(404);
      expect(code(response)).toBe('hotel_not_found');
    }
    await get('/public/hotels/khong-phai-uuid/offers', hourWindow).expect(400);
  });

  it('khung giờ app không cho đặt thì 400 invalid_window', async () => {
    const response = await get(`/public/hotels/${beta.id}/offers`, {
      ...hourWindow,
      endsAt: new Date(firstStart + 9 * HOUR).toISOString(),
    }).expect(400);
    expect(code(response)).toBe('invalid_window');
  });

  it('chỗ đang giữ làm giảm số phòng còn, chỗ giữ quá hạn thì không', async () => {
    const holdId = await hold(beta, 'STANDARD');
    expect(await left(beta, 'STANDARD')).toBe(1);
    expect(await left(beta, 'DELUXE')).toBe(1);

    // Quá hạn nhưng chưa ai nhả: vẫn còn trong số đếm `held` của database.
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [holdId],
    );
    expect(await left(beta, 'STANDARD')).toBe(2);
    expect(
      (await search(areas.q1)).find((h) => h.id === beta.id)?.roomsLeft,
    ).toBe(3);

    // Chỉ đọc: tìm phòng không tự nhả chỗ giữ, không ghi gì.
    const { rows } = await pool.query<{ status: string; held: number }>(
      `SELECT b.status, (SELECT max(held) FROM room_availability)::int AS held
       FROM bookings b WHERE b.id = $1`,
      [holdId],
    );
    expect(rows).toEqual([{ status: 'held', held: 1 }]);
  });

  describe('chỗ giữ của chính máy đang hỏi (x-device-key không bắt buộc)', () => {
    const ask = (path: string, query: object, device: string) =>
      get(path, query).set('x-device-key', device);
    const leftFor = async (device: string, window: object = hourWindow) => {
      const response = await ask(
        `/public/hotels/${alpha.id}/offers`,
        window,
        device,
      ).expect(200);
      expect(response.headers['cache-control']).toBe('no-store');
      expect(response.text).not.toContain(device);
      return (response.body as Offer[])[0].roomsLeft;
    };
    const listed = async (device: string) => {
      const response = await ask(
        '/public/hotels',
        { areaId: areas.q1, ...hourWindow },
        device,
      ).expect(200);
      expect(response.headers['cache-control']).toBe('no-store');
      return (response.body as Listing[]).find((h) => h.id === alpha.id)
        ?.roomsLeft;
    };
    const holdAs = (device: string, window: object = hourWindow) =>
      request(app.getHttpServer())
        .post('/public/holds')
        .set('x-forwarded-for', newIp())
        .set('x-device-key', device)
        .send({
          hotelId: alpha.id,
          roomTypeId: alpha.types.STANDARD,
          ...window,
        });

    it('phòng cuối do máy này giữ vẫn hiện còn, và giữ lại được đúng chỗ đó', async () => {
      const device = newDevice();
      const first = await holdAs(device).expect(201);
      expect(await leftFor(device)).toBe(1);
      expect(await listed(device)).toBe(1);
      // Máy khác và người không gửi mã vẫn thấy hết phòng.
      expect(await leftFor(newDevice())).toBe(0);
      expect(await listed(newDevice())).toBe(0);
      expect(await left(alpha, 'STANDARD')).toBe(0);
      const again = await holdAs(device).expect(201);
      expect((again.body as { holdId: string }).holdId).toBe(
        (first.body as { holdId: string }).holdId,
      );
    });

    it('khác khung giờ hoặc khác loại ở thì không cộng', async () => {
      const device = newDevice();
      await holdAs(device).expect(201);
      const longer = {
        ...hourWindow,
        endsAt: new Date(firstStart + 3 * HOUR).toISOString(),
      };
      expect(await leftFor(device, longer)).toBe(0);
      await pool.query(`UPDATE booking_rooms SET stay_type = 'day'`);
      expect(await leftFor(device)).toBe(0);
    });

    it('chỗ giữ quá hạn chỉ cộng một lần; đã xác nhận thì không cộng', async () => {
      const device = newDevice();
      const { body } = await holdAs(device).expect(201);
      const id = (body as { holdId: string }).holdId;
      await pool.query(
        `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
        [id],
      );
      expect(await leftFor(device)).toBe(1);
      await pool.query(
        `UPDATE bookings SET hold_expires_at = now() + interval '5 minutes' WHERE id = $1`,
        [id],
      );
      await request(app.getHttpServer())
        .post(`/public/holds/${id}/confirm`)
        .set('x-forwarded-for', newIp())
        .set('x-device-key', device)
        .send({ nickname: 'May' })
        .expect((r) => expect(r.status).toBeLessThan(300));
      expect(await leftFor(device)).toBe(0);
    });

    it('hạng nhiều phòng: đúng số phòng như trước khi máy này giữ', async () => {
      const device = newDevice();
      await holdAs(device)
        .send({ hotelId: beta.id, roomTypeId: beta.types.STANDARD })
        .expect(201);
      const response = await ask(
        `/public/hotels/${beta.id}/offers`,
        hourWindow,
        device,
      ).expect(200);
      expect((response.body as Offer[]).map((o) => o.roomsLeft)).toEqual([
        2, 1,
      ]);
    });

    it('số mở bán về 0 sau khi giữ: máy chủ vẫn trả lại chỗ cũ nên vẫn hiện còn', async () => {
      const device = newDevice();
      await holdAs(device).expect(201);
      await pool.query(
        `INSERT INTO room_sale_caps (hotel_id, room_type_id, period, rooms)
         VALUES ($1, $2, tstzrange($3::timestamptz - interval '1 day', $3::timestamptz + interval '1 day'), 0)`,
        [alpha.id, alpha.types.STANDARD, hourWindow.startsAt],
      );
      try {
        expect(await leftFor(device)).toBe(1);
        await holdAs(device).expect(201);
        expect(await leftFor(newDevice())).toBe(0);
      } finally {
        await pool.query('DELETE FROM room_sale_caps');
      }
    });

    it('mã máy sai dạng thì bỏ qua như không gửi', async () => {
      await hold(alpha, 'STANDARD');
      expect(await leftFor('sai-dang')).toBe(0);
    });
  });

  it('phòng khách quá giờ chưa trả phòng coi như còn bận, không bán vượt', async () => {
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'walk_in') RETURNING id`,
      [beta.id],
    );
    const { rows: stay } = await pool.query<{ id: string }>(
      `INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       SELECT $1, $2, r.room_type_id, r.id, 'hour',
         now() - interval '3 hours', now() - interval '10 minutes'
       FROM rooms r WHERE r.hotel_id = $1 AND r.code = '102'
       RETURNING id`,
      [beta.id, rows[0].id],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
      [stay[0].id],
    );
    expect(await left(beta, 'STANDARD')).toBe(1);
    expect(
      (await search(areas.q1)).find((h) => h.id === beta.id)?.roomsLeft,
    ).toBe(2);

    await hold(beta, 'STANDARD');
    expect(await left(beta, 'STANDARD')).toBe(0);
    const response = await request(app.getHttpServer())
      .post('/public/holds')
      .set('x-forwarded-for', newIp())
      .set('x-device-key', newDevice())
      .send({
        hotelId: beta.id,
        roomTypeId: beta.types.STANDARD,
        ...hourWindow,
      })
      .expect(409);
    expect(code(response)).toBe('sold_out');
  });

  it('phút dọn phòng tính vào khung giờ, như lúc giữ chỗ', async () => {
    // Khách trước ra lúc khách sau vào: vẫn chiếm 15 phút dọn của block đầu.
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'walk_in') RETURNING id`,
      [delta.id],
    );
    await pool.query(
      `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, 'hour', $4::timestamptz - interval '2 hours', $4)`,
      [delta.id, rows[0].id, delta.types.STANDARD, hourWindow.startsAt],
    );
    const [offer] = await offers(delta.id);
    expect(offer.roomsLeft).toBe(0);
  });
});

describe('bảng giá theo hạng phòng', () => {
  const setRate = (
    hotel: Hotel,
    typeCode: string,
    hourFirstVnd: number,
    extra: { hotelId?: string; nightVnd?: number } = {},
  ) =>
    pool.query(
      `INSERT INTO room_type_rates (room_type_id, hotel_id, hour_first_hours,
         hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 2, $3, 50000, $4, 600000)`,
      [
        hotel.types[typeCode],
        extra.hotelId ?? hotel.id,
        hourFirstVnd,
        extra.nightVnd ?? 400000,
      ],
    );
  const listing = async (hotel: Hotel, window: object = hourWindow) =>
    (await search(areas.q1, window)).find((h) => h.id === hotel.id);
  const priceOf = async (hotel: Hotel, typeCode: string, window: object) =>
    (await offers(hotel.id, window)).find(
      (o) => o.roomTypeId === hotel.types[typeCode],
    )?.priceVnd;

  afterEach(async () => {
    await pool.query('DELETE FROM room_type_rates');
    await pool.query('DELETE FROM room_rate_rules');
  });

  /** Ngày của khách sạn lúc `at`. */
  const dateOf = (at: string) =>
    new Date(Date.parse(at) + VN).toISOString().slice(0, 10);
  const addRule = (hotel: Hotel, typeCode: string, date: string, vnd: number) =>
    pool.query(
      `INSERT INTO room_rate_rules (hotel_id, room_type_id, name, date_from, date_to,
         hour_first_hours, hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 'Le', $3, $3, 2, $4, 0, $4, $4)`,
      [hotel.id, hotel.types[typeCode], date, vnd],
    );

  it('giá riêng khớp giờ nhận phòng đè giá thường, cả giá từ; ngày khác không đổi', async () => {
    await setRate(beta, 'STANDARD', 150000);
    await setRate(beta, 'DELUXE', 200000);
    await addRule(beta, 'STANDARD', dateOf(nightWindow.startsAt), 990000);
    // Hạng khác và khách sạn khác không bị ảnh hưởng.
    expect(await priceOf(beta, 'STANDARD', nightWindow)).toBe(990000);
    expect(await priceOf(beta, 'DELUXE', nightWindow)).toBe(400000);
    expect((await listing(beta, nightWindow))?.fromPriceVnd).toBe(400000);
    await addRule(beta, 'DELUXE', dateOf(nightWindow.startsAt), 100000);
    expect((await listing(beta, nightWindow))?.fromPriceVnd).toBe(100000);
    // Ngày trả phòng có giá riêng thì không tính: chỉ xét giờ nhận phòng.
    await pool.query('DELETE FROM room_rate_rules');
    await addRule(beta, 'STANDARD', dateOf(nightWindow.endsAt), 990000);
    expect(await priceOf(beta, 'STANDARD', nightWindow)).toBe(400000);
  });

  it('chưa có giá thường thì giá riêng không tạo ra giá', async () => {
    await addRule(beta, 'STANDARD', dateOf(hourWindow.startsAt), 990000);
    expect(await priceOf(beta, 'STANDARD', hourWindow)).toBeNull();
    expect((await listing(beta))?.fromPriceVnd).toBeNull();
  });

  it('trả giá theo loại lưu trú; hạng chưa có giá thì null', async () => {
    await setRate(beta, 'STANDARD', 150000, { nightVnd: 300000 });
    expect(await priceOf(beta, 'STANDARD', hourWindow)).toBe(150000);
    expect(
      await priceOf(beta, 'STANDARD', {
        ...hourWindow,
        endsAt: new Date(firstStart + 4 * HOUR).toISOString(),
      }),
    ).toBe(150000 + 2 * 50000);
    expect(await priceOf(beta, 'STANDARD', nightWindow)).toBe(300000);
    expect(await priceOf(beta, 'DELUXE', hourWindow)).toBeNull();
  });

  it('giá từ là giá thấp nhất trong các hạng còn phòng', async () => {
    await setRate(beta, 'STANDARD', 150000);
    await setRate(beta, 'DELUXE', 200000);
    expect((await listing(beta))?.fromPriceVnd).toBe(150000);
    await hold(beta, 'STANDARD');
    await hold(beta, 'STANDARD');
    expect((await listing(beta))?.fromPriceVnd).toBe(200000);
  });

  it('hạng còn phòng chưa có giá thì giá từ là null, không lấy giá hạng đã hết', async () => {
    await setRate(beta, 'STANDARD', 150000);
    await hold(beta, 'STANDARD');
    await hold(beta, 'STANDARD');
    const hotel = await listing(beta);
    expect(hotel?.roomsLeft).toBeGreaterThan(0);
    expect(hotel?.fromPriceVnd).toBeNull();
  });

  it('hết phòng mọi hạng thì vẫn hiện giá thấp nhất; chưa có giá thì null', async () => {
    await setRate(alpha, 'STANDARD', 120000);
    await hold(alpha, 'STANDARD');
    expect(await listing(alpha)).toMatchObject({
      roomsLeft: 0,
      fromPriceVnd: 120000,
    });
    expect((await listing(beta))?.fromPriceVnd).toBeNull();
  });

  it('database từ chối giá âm và giá trỏ sang hạng của khách sạn khác', async () => {
    await expect(setRate(beta, 'STANDARD', -1)).rejects.toMatchObject({
      code: '23514',
    });
    await expect(
      setRate(beta, 'STANDARD', 1000, { hotelId: alpha.id }),
    ).rejects.toMatchObject({ code: '23503' });
    await setRate(beta, 'STANDARD', 0);
    await expect(setRate(beta, 'STANDARD', 1000)).rejects.toMatchObject({
      code: '23505',
    });
  });
});

describe('quy tắc nhận khách của từng khách sạn', () => {
  const setRules = (hotel: Hotel, maxHours: number, bookableDays: number) =>
    pool.query(
      `UPDATE hotels SET guest_max_hours = $2, guest_bookable_days = $3 WHERE id = $1`,
      [hotel.id, maxHours, bookableDays],
    );
  afterEach(async () => {
    await setRules(beta, 8, 3);
  });

  const longWindow = {
    ...hourWindow,
    endsAt: new Date(firstStart + 10 * HOUR).toISOString(),
  };
  // 10:00 ngày thứ tư kể cả hôm nay, giờ Việt Nam.
  const farWindow = {
    stayType: 'hour',
    startsAt: new Date(today + 3 * DAY + 10 * HOUR).toISOString(),
    endsAt: new Date(today + 3 * DAY + 12 * HOUR).toISOString(),
  };

  it('danh sách trả quy tắc riêng, khung giờ xét theo quy tắc từng khách sạn', async () => {
    await setRules(beta, 12, 4);
    const listing = (await search(areas.q1)).find((h) => h.id === beta.id);
    expect(listing?.rules).toEqual({
      maxHours: 12,
      bookableDays: 4,
      dayLastStartHour: 27,
    });
    for (const window of [longWindow, farWindow]) {
      expect((await search(areas.q1, window)).map((h) => h.id)).toEqual([
        beta.id,
      ]);
      expect(await offers(beta.id, window)).toHaveLength(2);
      const response = await get(
        `/public/hotels/${alpha.id}/offers`,
        window,
      ).expect(400);
      expect(code(response)).toBe('invalid_window');
    }
  });

  it('giữ chỗ theo quy tắc của khách sạn', async () => {
    const holdLong = (hotel: Hotel) =>
      request(app.getHttpServer())
        .post('/public/holds')
        .set('x-forwarded-for', newIp())
        .set('x-device-key', newDevice())
        .send({
          hotelId: hotel.id,
          roomTypeId: hotel.types.STANDARD,
          ...longWindow,
        });
    expect(code(await holdLong(beta).expect(400))).toBe('invalid_window');
    await setRules(beta, 12, 3);
    await holdLong(beta).expect(201);
    expect(code(await holdLong(alpha).expect(400))).toBe('invalid_window');
  });

  it('quy tắc siết lại sau khi giữ: gửi lại đúng chỗ đang giữ vẫn nhận lại chỗ đó', async () => {
    const device = newDevice();
    const holdAs = (window: object) =>
      request(app.getHttpServer())
        .post('/public/holds')
        .set('x-forwarded-for', newIp())
        .set('x-device-key', device)
        .send({ hotelId: beta.id, roomTypeId: beta.types.STANDARD, ...window });
    await setRules(beta, 12, 3);
    const first = (await holdAs(longWindow).expect(201)).body as {
      holdId: string;
    };
    await setRules(beta, 8, 3);

    const again = (await holdAs(longWindow).expect(201)).body as {
      holdId: string;
    };
    expect(again.holdId).toBe(first.holdId);

    // Chỗ mới sai quy tắc thì 400, chỗ cũ vẫn còn nguyên.
    const longer = {
      ...longWindow,
      endsAt: new Date(firstStart + 11 * HOUR).toISOString(),
    };
    expect(code(await holdAs(longer).expect(400))).toBe('invalid_window');
    const { rows } = await pool.query<{ status: string }>(
      'SELECT status FROM bookings WHERE id = $1',
      [first.holdId],
    );
    expect(rows).toEqual([{ status: 'held' }]);
  });
});

describe('giới hạn tần suất', () => {
  it('quá 60 lần một phút từ một IP thì 429, đếm riêng từng API', async () => {
    const ip = '192.0.2.10';
    for (let i = 0; i < 60; i++) {
      await get('/public/areas', {}, ip).expect(200);
    }
    await get('/public/areas', {}, ip).expect(429);
    await get('/public/areas', {}, '192.0.2.11').expect(200);
    await get('/public/hotels', { areaId: areas.q1, ...hourWindow }, ip).expect(
      200,
    );
  });
});
