import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

interface Rule {
  id: string;
  roomTypeId: string;
  name: string;
  updatedAt: string;
  [key: string]: unknown;
}

const PASSWORD = 'mat-khau-dung-1';
const UNKNOWN = '00000000-0000-4000-8000-000000000000';
const MAX = 50;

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

const PATH = '/hotel/rate-rules';
const http = () => request(app.getHttpServer());
const call = (
  who: string,
  method: 'get' | 'post' | 'put' | 'delete',
  path = PATH,
  body?: object,
) => {
  const sent = http()
    [method](path)
    .set('Authorization', `Bearer ${tokens[who]}`);
  return body ? sent.send(body) : sent;
};
const rule = (change: object = {}) => ({
  roomTypeId: standard,
  name: 'Tối cuối tuần',
  dateFrom: null,
  dateTo: null,
  weekdays: [6, 7],
  timeFrom: '22:00',
  timeTo: '06:00',
  hourFirstHours: 2,
  hourFirstVnd: 200_000,
  hourExtraVnd: 60_000,
  nightVnd: 400_000,
  dayVnd: 1_000_000_000,
  ...change,
});
const create = async (who = 'CHU', change: object = {}) =>
  (await call(who, 'post', PATH, rule(change)).expect(201)).body as Rule;
const list = async (who = 'LT') =>
  (await call(who, 'get').expect(200)).body as Rule[];
const code = (response: request.Response) =>
  (response.body as { errorCode?: string }).errorCode;
const audit = async () =>
  (
    await pool.query<{ action: string; details: Record<string, unknown> }>(
      `SELECT action, actor_id, target_type, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE 'hotel.rate_rule%' ORDER BY id`,
      [hotelA],
    )
  ).rows;
/** Thêm thẳng vào database cho đủ `n` luật của hạng. */
const fill = (roomTypeId: string, n: number) =>
  pool.query(
    `INSERT INTO room_rate_rules (hotel_id, room_type_id, name, weekdays, hour_first_hours,
       hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
     SELECT $1, $2, 'Luat ' || i, '{6}', 2, 1, 1, 1, 1 FROM generate_series(1, $3) i`,
    [hotelA, roomTypeId, n],
  );
const countOf = async (roomTypeId: string) =>
  (
    await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM room_rate_rules WHERE room_type_id = $1',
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
  for (const [staffCode, hotelId, hotelCode, role] of staff) {
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, staffCode, role, passwordHash],
    );
    ids[staffCode] = added[0].id;
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode, password: PASSWORD })
      .expect(200);
    tokens[staffCode] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE room_rate_rules, audit_log;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

describe('quyền và cô lập khách sạn', () => {
  it('mọi vai trò xem được, chỉ luật của khách sạn mình, xếp theo hạng rồi lúc tạo', async () => {
    const d = await create('CHU', { roomTypeId: deluxe });
    const s1 = await create('QL', { name: 'Một' });
    const s2 = await create('CHU', { name: 'Hai' });
    await create('CHUB', { roomTypeId: typeB });
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      expect(await list(who)).toEqual([s1, s2, d]);
    }
  });

  it('lễ tân, kế toán không sửa được; chưa đăng nhập 401', async () => {
    const { id } = await create();
    for (const who of ['LT', 'KT']) {
      await call(who, 'post', PATH, rule()).expect(403);
      await call(who, 'put', `${PATH}/${id}`, rule()).expect(403);
      await call(who, 'delete', `${PATH}/${id}`).expect(403);
    }
    await http().get(PATH).expect(401);
    await http().post(PATH).send(rule()).expect(401);
    await http().put(`${PATH}/${id}`).send(rule()).expect(401);
    await http().delete(`${PATH}/${id}`).expect(401);
    expect(await list()).toHaveLength(1);
  });

  it('hạng hoặc luật của khách sạn khác thì 404, không đổi gì', async () => {
    const mine = await create();
    for (const roomTypeId of [typeB, UNKNOWN]) {
      const body = rule({ roomTypeId });
      expect(code(await call('CHU', 'post', PATH, body).expect(404))).toBe(
        'room_type_not_found',
      );
      expect(
        code(await call('CHU', 'put', `${PATH}/${mine.id}`, body).expect(404)),
      ).toBe('room_type_not_found');
    }
    for (const [who, id, roomTypeId] of [
      ['CHUB', mine.id, typeB],
      ['CHU', UNKNOWN, standard],
    ]) {
      const path = `${PATH}/${id}`;
      const body = rule({ roomTypeId });
      expect(code(await call(who, 'put', path, body).expect(404))).toBe(
        'rate_rule_not_found',
      );
      expect(code(await call(who, 'delete', path).expect(404))).toBe(
        'rate_rule_not_found',
      );
    }
    await call('CHU', 'delete', `${PATH}/khong-phai-uuid`).expect(400);
    expect(await list()).toEqual([mine]);
    expect(await audit()).toHaveLength(1);
  });

  it('database cũng không cho luật trỏ sang hạng của khách sạn khác', async () => {
    await expect(fill(typeB, 1)).rejects.toMatchObject({
      constraint: 'room_rate_rules_room_type_fkey',
    });
  });
});

describe('thêm, sửa, xoá', () => {
  it('thêm: trả đủ trường, đọc lại giống hệt, có nhật ký', async () => {
    const added = await create('CHU', {
      name: '  Tối cuối tuần ',
      weekdays: [7, 6],
    });
    expect(added).toEqual({
      ...rule(),
      id: expect.any(String) as string,
      updatedAt: expect.stringMatching(/^\d{4}-.*Z$/) as string,
    });
    const holiday = await create('CHU', {
      name: 'Tết',
      dateFrom: '2027-02-05',
      dateTo: '2027-02-10',
      weekdays: null,
      timeFrom: null,
      timeTo: null,
    });
    expect(holiday).toMatchObject({
      dateFrom: '2027-02-05',
      dateTo: '2027-02-10',
      weekdays: null,
      timeFrom: null,
      timeTo: null,
    });
    expect(await list()).toEqual([added, holiday]);
    expect((await audit())[0]).toEqual({
      action: 'hotel.rate_rule_created',
      actor_id: ids.CHU,
      target_type: 'rate_rule',
      target_id: added.id,
      // Trường không dùng (ngày) không ghi.
      details: {
        roomTypeIdFrom: null,
        roomTypeIdTo: standard,
        nameFrom: null,
        nameTo: 'Tối cuối tuần',
        weekdaysFrom: null,
        weekdaysTo: '6,7',
        timeFromFrom: null,
        timeFromTo: '22:00',
        timeToFrom: null,
        timeToTo: '06:00',
        hourFirstHoursFrom: null,
        hourFirstHoursTo: 2,
        hourFirstVndFrom: null,
        hourFirstVndTo: 200_000,
        hourExtraVndFrom: null,
        hourExtraVndTo: 60_000,
        nightVndFrom: null,
        nightVndTo: 400_000,
        dayVndFrom: null,
        dayVndTo: 1_000_000_000,
      },
    });
  });

  it('giá trị sai thì 400, không ghi gì', async () => {
    const { id } = await create();
    for (const change of [
      { name: '' },
      { weekdays: [] },
      { weekdays: [6, 6] },
      { timeTo: null },
      { timeTo: '22:00' },
      { dateFrom: '2027-01-02', dateTo: '2027-01-01' },
      { weekdays: null, timeFrom: null, timeTo: null },
      { nightVnd: '400000' },
      { dayVnd: 1_000_000_001 },
      { hotelId: hotelB },
    ]) {
      await call('CHU', 'post', PATH, rule(change)).expect(400);
      await call('CHU', 'put', `${PATH}/${id}`, rule(change)).expect(400);
    }
    expect(await list()).toHaveLength(1);
    expect(await audit()).toHaveLength(1);
  });

  it('sửa: chỉ ghi nhật ký phần đổi; gửi lại y hệt thì không ghi, không 409', async () => {
    const before = await create();
    const path = `${PATH}/${before.id}`;
    const body = {
      ...rule({ weekdays: [6], nightVnd: 450_000 }),
      expectedUpdatedAt: before.updatedAt,
    };
    const after = (await call('QL', 'put', path, body).expect(200))
      .body as Rule;
    expect(after).toEqual({
      ...before,
      weekdays: [6],
      nightVnd: 450_000,
      updatedAt: after.updatedAt,
    });
    expect(after.updatedAt).not.toBe(before.updatedAt);
    // Mất phản hồi rồi gửi lại: expectedUpdatedAt đã cũ nhưng nội dung đã đúng.
    expect((await call('QL', 'put', path, body).expect(200)).body).toEqual(
      after,
    );
    expect((await audit()).slice(1)).toEqual([
      {
        action: 'hotel.rate_rule_updated',
        actor_id: ids.QL,
        target_type: 'rate_rule',
        target_id: before.id,
        details: {
          weekdaysFrom: '6,7',
          weekdaysTo: '6',
          nightVndFrom: 400_000,
          nightVndTo: 450_000,
        },
      },
    ]);
  });

  it('luật đã đổi từ lúc mở form thì 409; không gửi expectedUpdatedAt thì không so', async () => {
    const before = await create();
    const path = `${PATH}/${before.id}`;
    await call('CHU', 'put', path, rule({ nightVnd: 1 })).expect(200);
    const stale = {
      ...rule({ nightVnd: 2 }),
      expectedUpdatedAt: before.updatedAt,
    };
    expect(code(await call('QL', 'put', path, stale).expect(409))).toBe(
      'rate_rule_changed',
    );
    expect((await list())[0].nightVnd).toBe(1);
    await call('QL', 'put', path, rule({ nightVnd: 2 })).expect(200);
    expect((await list())[0].nightVnd).toBe(2);
  });

  it('người sau chờ khoá xong phải thấy bản người trước vừa ghi: 409', async () => {
    const before = await create();
    const other = await pool.connect();
    try {
      await other.query('BEGIN');
      await other.query(
        'UPDATE room_rate_rules SET night_vnd = 1 WHERE id = $1',
        [before.id],
      );
      const pending = call('QL', 'put', `${PATH}/${before.id}`, {
        ...rule({ nightVnd: 2 }),
        expectedUpdatedAt: before.updatedAt,
      }).then((res) => res);
      await vi.waitFor(async () => {
        const { rows } = await pool.query(
          `SELECT 1 FROM pg_stat_activity
           WHERE datname = current_database() AND wait_event_type = 'Lock'`,
        );
        expect(rows).toHaveLength(1);
      }, 5_000);
      await other.query('COMMIT');
      expect(code(await pending)).toBe('rate_rule_changed');
    } finally {
      await other.query('ROLLBACK');
      other.release();
    }
    expect((await list())[0].nightVnd).toBe(1);
  });

  it('xoá luật đã bị người khác sửa: 409, giữ bản mới; mốc sai dạng thì 400', async () => {
    const before = await create();
    const path = `${PATH}/${before.id}`;
    const seen = (at: string) =>
      `${path}?expectedUpdatedAt=${encodeURIComponent(at)}`;
    await call('CHU', 'put', path, rule({ nightVnd: 1 })).expect(200);
    expect(
      code(await call('QL', 'delete', seen(before.updatedAt)).expect(409)),
    ).toBe('rate_rule_changed');
    await call('QL', 'delete', seen('hom qua')).expect(400);
    const [now] = await list();
    expect(now.nightVnd).toBe(1);
    await call('QL', 'delete', seen(now.updatedAt)).expect(204);
    expect(await list()).toEqual([]);
  });

  it('xoá: 204, có nhật ký giá cũ; xoá lại thì 404', async () => {
    const { id } = await create();
    await call('QL', 'delete', `${PATH}/${id}`).expect(204);
    expect(await list()).toEqual([]);
    expect(code(await call('QL', 'delete', `${PATH}/${id}`).expect(404))).toBe(
      'rate_rule_not_found',
    );
    const entries = await audit();
    expect(entries).toHaveLength(2);
    expect(entries[1]).toMatchObject({
      action: 'hotel.rate_rule_deleted',
      actor_id: ids.QL,
      target_id: id,
      details: {
        nameFrom: 'Tối cuối tuần',
        nameTo: null,
        weekdaysFrom: '6,7',
        weekdaysTo: null,
        nightVndFrom: 400_000,
        nightVndTo: null,
      },
    });
  });
});

describe('tối đa 50 luật một hạng', () => {
  it('hai người thêm cùng lúc khi còn một chỗ: chỉ một người được', async () => {
    await fill(standard, MAX - 1);
    const results = await Promise.all(
      Array.from({ length: 5 }, () =>
        call('CHU', 'post', PATH, rule()).then((res) => res),
      ),
    );
    expect(results.map((r) => r.status).toSorted((a, b) => a - b)).toEqual([
      201, 409, 409, 409, 409,
    ]);
    expect(code(results.find((r) => r.status === 409)!)).toBe(
      'too_many_rate_rules',
    );
    expect(await countOf(standard)).toBe(MAX);
  });

  it('hạng đầy vẫn sửa được luật cũ, hạng khác vẫn thêm được, không chuyển luật vào', async () => {
    const own = await create();
    await fill(standard, MAX - 1);
    await call('CHU', 'put', `${PATH}/${own.id}`, rule({ nightVnd: 5 })).expect(
      200,
    );
    const other = await create('CHU', { roomTypeId: deluxe });
    expect(
      code(await call('CHU', 'put', `${PATH}/${other.id}`, rule()).expect(409)),
    ).toBe('too_many_rate_rules');
    await call(
      'CHU',
      'put',
      `${PATH}/${own.id}`,
      rule({ roomTypeId: deluxe }),
    ).expect(200);
    expect(await countOf(standard)).toBe(MAX - 1);
    expect(await countOf(deluxe)).toBe(2);
  });
});

describe('ràng buộc của database', () => {
  const insert = (change: object) => {
    const row: Record<string, unknown> = {
      hotel_id: hotelA,
      room_type_id: standard,
      name: 'x',
      weekdays: '{6}',
      hour_first_hours: 2,
      hour_first_vnd: 1,
      hour_extra_vnd: 1,
      night_vnd: 1,
      day_vnd: 1,
      ...change,
    };
    const keys = Object.keys(row);
    return pool.query(
      `INSERT INTO room_rate_rules (${keys.join(', ')})
       VALUES (${keys.map((_, i) => `$${i + 1}`).join(', ')})`,
      Object.values(row),
    );
  };

  it.each([
    ['name_valid', { name: ' x' }],
    ['name_valid', { name: '' }],
    ['name_valid', { name: 'a'.repeat(61) }],
    ['dates_valid', { date_from: '2027-01-01' }],
    ['dates_valid', { date_from: '2027-01-02', date_to: '2027-01-01' }],
    ['weekdays_valid', { weekdays: '{}' }],
    ['weekdays_valid', { weekdays: '{0}' }],
    ['weekdays_valid', { weekdays: '{6,8}' }],
    ['weekdays_valid', { weekdays: '{6,6}' }],
    ['weekdays_valid', { weekdays: '{NULL}' }],
    ['weekdays_valid', { weekdays: '{6,NULL}' }],
    ['times_valid', { time_from: '18:00' }],
    ['times_valid', { time_from: '18:00', time_to: '18:00' }],
    ['times_valid', { time_from: '18:00', time_to: '24:00' }],
    ['times_valid', { time_from: '18:00:30', time_to: '20:00' }],
    ['has_condition', { weekdays: null }],
    ['hour_first_hours_check', { hour_first_hours: 25 }],
    ['night_vnd_check', { night_vnd: -1 }],
    ['day_vnd_check', { day_vnd: 1_000_000_001 }],
  ])('%s: %j', async (constraint, change) => {
    await expect(insert(change)).rejects.toMatchObject({
      constraint: `room_rate_rules_${constraint}`,
    });
  });

  it('dòng hợp lệ thì ghi được', async () => {
    await insert({ weekdays: '{1,2,3,4,5,6,7}' });
    await insert({ weekdays: null, time_from: '22:00', time_to: '06:00' });
    await insert({
      weekdays: null,
      date_from: '2027-01-01',
      date_to: '2027-01-01',
    });
    expect(await countOf(standard)).toBe(3);
  });
});
