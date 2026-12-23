import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { AckStatsView } from '../src/alert/ack-stats.js';
import type { LateAcksView } from '../src/alert/late-acks.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const PATH = '/hotel/ack-stats';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
const tokens: Record<string, string> = {};
const hotels = {} as Record<'A' | 'B', { id: string; owner: string }>;
const staffIds: Record<string, string> = {};

/**
 * Múi giờ cố định cho giờ địa phương lúc chạy test rơi vào khoảng 12:00–12:59, để lùi vài
 * phút không lỡ sang hôm trước. `Etc/GMT-7` là UTC+7.
 */
function noonZone(): string {
  let offset = 12 - new Date().getUTCHours();
  if (offset > 12) offset -= 24;
  if (offset < -11) offset += 24;
  if (offset === 0) return 'Etc/GMT';
  return offset > 0 ? `Etc/GMT-${offset}` : `Etc/GMT+${-offset}`;
}

const get = (token: string, query = '') =>
  request(app.getHttpServer())
    .get(PATH + query)
    .set('Authorization', `Bearer ${token}`);

/** Ngày địa phương của mốc `now() - ago` theo múi giờ khách sạn. */
const localDay = async (hotel: 'A' | 'B', ago: string) =>
  (
    await pool.query<{ day: string }>(
      `SELECT to_char(((now() - $2::interval) AT TIME ZONE h.timezone)::date, 'YYYY-MM-DD') AS day
       FROM hotels h WHERE h.id = $1`,
      [hotels[hotel].id, ago],
    )
  ).rows[0].day;

/**
 * Đơn khách đặt bắt đầu chờ lúc `now() - ago`, hạn 60 giây. `ackAfter`: số giây sau lúc bắt
 * đầu chờ thì có người nhận; `null` là chưa ai nhận.
 */
async function order(
  hotel: 'A' | 'B',
  ago: string,
  ackAfter: number | null,
  cancel = false,
): Promise<string> {
  const h = hotels[hotel];
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status, needs_ack)
     VALUES ($1, 'direct', 'confirmed', true) RETURNING id`,
    [h.id],
  );
  const id = rows[0].id;
  await pool.query(
    `UPDATE booking_acks SET waiting_since = now() - $2::interval,
       escalate_at = now() - $2::interval + interval '60 seconds'
     WHERE booking_id = $1`,
    [id, ago],
  );
  if (ackAfter !== null) {
    await pool.query(
      `UPDATE booking_acks SET status = 'acknowledged', acknowledged_by = $2,
         acknowledged_at = waiting_since + make_interval(secs => $3)
       WHERE booking_id = $1`,
      [id, h.owner, ackAfter],
    );
  }
  if (cancel) {
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      id,
    ]);
  }
  return id;
}

async function message(
  hotel: 'A' | 'B',
  booking: string,
  status: 'sending' | 'accepted' | 'unknown' | 'failed' | 'skipped',
  ago = '5 minutes',
) {
  const h = hotels[hotel];
  const sent = status !== 'skipped';
  const finished = status !== 'sending';
  // Mỗi (đơn, số) một tin: thêm số mới cho mỗi tin của cùng đơn.
  const contact = randomUUID();
  await pool.query(
    `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
     VALUES ($1, $2, 'Quay', 'v1.abc', '123', $3)`,
    [contact, h.id, h.owner],
  );
  await pool.query(
    `INSERT INTO alert_messages
       (hotel_id, booking_id, contact_id, status, attempts, sending_at, finished_at, error_code)
     VALUES ($1, $2, $3, $4, $5,
       CASE WHEN $6 THEN now() - $8::interval END,
       CASE WHEN $7 THEN now() - $8::interval END,
       CASE $4 WHEN 'failed' THEN 'rejected' WHEN 'skipped' THEN 'daily_limit' END)`,
    [h.id, booking, contact, status, sent ? 1 : 0, sent, finished, ago],
  );
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hash = await new PasswordHasher({ logN: 10 }).hash(PASSWORD);
  const zone = noonZone();
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code, timezone)
     VALUES ('A', 'KSA', $1), ('B', 'KSB', $1) RETURNING id`,
    [zone],
  );
  const people: [string, string, string, StaffRole][] = [
    ['A_CHU', rows[0].id, 'CHU', 'owner'],
    ['A_QL', rows[0].id, 'QL', 'manager'],
    ['A_LT', rows[0].id, 'LT', 'receptionist'],
    ['A_KT', rows[0].id, 'KT', 'accountant'],
    ['B_CHU', rows[1].id, 'CHU', 'owner'],
  ];
  const ids: Record<string, string> = {};
  for (const [name, hotelId, code, role] of people) {
    const staff = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, hash],
    );
    ids[name] = staff.rows[0].id;
    staffIds[name] = staff.rows[0].id;
  }
  hotels.A = { id: rows[0].id, owner: ids.A_CHU };
  hotels.B = { id: rows[1].id, owner: ids.B_CHU };
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(new PasswordHasher({ logN: 10 }))
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  for (const [name, , code] of people) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: `KS${name[0]}`, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[name] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query('DELETE FROM alert_messages');
  await pool.query('DELETE FROM alert_contacts');
  await pool.query('DELETE FROM booking_acks');
});

describe('quyen', () => {
  it('chua dang nhap thi 401', async () => {
    await request(app.getHttpServer()).get(PATH).expect(401);
  });

  it('le tan va ke toan khong xem duoc', async () => {
    await get(tokens.A_LT).expect(403);
    await get(tokens.A_KT).expect(403);
  });

  it.each(['A_CHU', 'A_QL'])('%s xem duoc', async (who) => {
    await get(tokens[who]).expect(200);
  });

  it.each(['?days=0', '?days=31', '?days=abc', '?days=1.5', '?hotelId=x'])(
    'tham so sai %s thi 400',
    async (query) => {
      await get(tokens.A_CHU, query).expect(400);
    },
  );
});

describe('so do', () => {
  it('chua co gi: du 7 ngay, so bang 0, ngay cuoi la hom nay', async () => {
    const body = (await get(tokens.A_CHU).expect(200)).body as AckStatsView;
    expect(body.daily).toHaveLength(7);
    expect(body.daily.at(-1)?.day).toBe(await localDay('A', '0 seconds'));
    expect(body.daily[0].day).toBe(await localDay('A', '6 days'));
    expect(body.totals).toEqual({
      orders: 0,
      acknowledgedInTime: 0,
      acknowledgedLate: 0,
      notAcknowledged: 0,
      messages: 0,
    });
  });

  it('dem dung tung loai, theo ngay, chi khach san minh', async () => {
    const inTime = await order('A', '10 minutes', 30);
    await order('A', '10 minutes', 60); // đúng hạn vẫn tính là kịp
    await order('A', '10 minutes', 120); // nhận muộn
    const missed = await order('A', '10 minutes', null); // quá hạn chưa ai nhận
    await order('A', '10 minutes', null, true); // huỷ khi chưa ai nhận: không tính
    await order('A', '10 minutes', 120, true); // nhận muộn rồi huỷ: không tính
    await order('A', '20 seconds', null); // còn trong 60 giây: chưa tính
    await order('A', '20 seconds', 5); // nhận ngay trong 60 giây: tính
    const old = await order('A', '2 days', 10);
    await order('A', '40 days', 10); // ngoài khoảng xem
    const other = await order('B', '10 minutes', null);

    await message('A', missed, 'accepted');
    await message('A', missed, 'unknown');
    await message('A', missed, 'sending');
    await message('A', missed, 'failed'); // không tính: không tốn tiền
    await message('A', missed, 'skipped');
    await message('A', inTime, 'accepted', '2 days');
    await message('A', old, 'accepted', '40 days');
    await message('B', other, 'accepted');

    const body = (await get(tokens.A_QL).expect(200)).body as AckStatsView;
    const today = await localDay('A', '0 seconds');
    const twoDaysAgo = await localDay('A', '2 days');
    expect(body.daily.find((d) => d.day === today)).toEqual({
      day: today,
      orders: 5,
      acknowledgedInTime: 3,
      acknowledgedLate: 1,
      notAcknowledged: 1,
      messages: 3,
    });
    expect(body.daily.find((d) => d.day === twoDaysAgo)).toEqual({
      day: twoDaysAgo,
      orders: 1,
      acknowledgedInTime: 1,
      acknowledgedLate: 0,
      notAcknowledged: 0,
      messages: 1,
    });
    expect(body.totals).toEqual({
      orders: 6,
      acknowledgedInTime: 4,
      acknowledgedLate: 1,
      notAcknowledged: 1,
      messages: 4,
    });

    const month = (await get(tokens.A_CHU, '?days=30').expect(200))
      .body as AckStatsView;
    expect(month.daily).toHaveLength(30);
    expect(month.totals.orders).toBe(6); // đơn 40 ngày trước vẫn ngoài khoảng

    const one = (await get(tokens.A_CHU, '?days=1').expect(200))
      .body as AckStatsView;
    expect(one.daily).toHaveLength(1);
    expect(one.totals).toMatchObject({ orders: 5, messages: 3 });

    const b = (await get(tokens.B_CHU).expect(200)).body as AckStatsView;
    expect(b.totals).toEqual({
      orders: 1,
      acknowledgedInTime: 0,
      acknowledgedLate: 0,
      notAcknowledged: 1,
      messages: 1,
    });
  });
});

describe('don nhan tre theo le tan', () => {
  // Múi giờ cố định khác UTC, để biên tháng tính nhầm theo UTC là lộ ngay.
  let zones: { id: string; timezone: string }[];
  beforeAll(async () => {
    zones = (
      await pool.query<{ id: string; timezone: string }>(
        'SELECT id, timezone FROM hotels',
      )
    ).rows;
    await pool.query(`UPDATE hotels SET timezone = 'Asia/Ho_Chi_Minh'`);
  });
  afterAll(async () => {
    for (const { id, timezone } of zones) {
      await pool.query('UPDATE hotels SET timezone = $2 WHERE id = $1', [
        id,
        timezone,
      ]);
    }
  });

  const late = (token: string, month: string) =>
    get(token, `/late?month=${month}`);

  /** Đơn bắt đầu chờ lúc `since` (giờ khách sạn), `who` nhận sau `ackAfter` giây. */
  async function ackedAt(who: string, since: string, ackAfter: number) {
    const hotel = who[0] as 'A' | 'B';
    const id = await order(hotel, '10 minutes', null);
    await pool.query(
      `UPDATE booking_acks a SET waiting_since = $2::timestamp AT TIME ZONE h.timezone,
         escalate_at = $2::timestamp AT TIME ZONE h.timezone + interval '60 seconds'
       FROM hotels h WHERE a.booking_id = $1 AND h.id = a.hotel_id`,
      [id, since],
    );
    await pool.query(
      `UPDATE booking_acks SET status = 'acknowledged', acknowledged_by = $2,
         acknowledged_at = waiting_since + make_interval(secs => $3)
       WHERE booking_id = $1`,
      [id, staffIds[who], ackAfter],
    );
    const { rows } = await pool.query<{ code: string }>(
      'SELECT code FROM bookings WHERE id = $1',
      [id],
    );
    return { id, code: rows[0].code };
  }

  it('chi chu va quan ly xem, thang sai thi 400', async () => {
    await request(app.getHttpServer())
      .get(`${PATH}/late?month=2026-11`)
      .expect(401);
    await late(tokens.A_LT, '2026-11').expect(403);
    await late(tokens.A_KT, '2026-11').expect(403);
    await late(tokens.A_QL, '2026-11').expect(200);
    await late(tokens.A_CHU, '2026-13').expect(400);
    await get(tokens.A_CHU, '/late').expect(400);
  });

  it('dem theo thang gio khach san, bo don huy, chi khach san minh', async () => {
    const first = await ackedAt('A_LT', '2026-11-01 00:00:00', 61);
    const last = await ackedAt('A_LT', '2026-11-30 23:59:30', 200);
    await ackedAt('A_LT', '2026-11-10 08:00:00', 60); // đúng hạn: không trễ
    await ackedAt('A_LT', '2026-10-31 23:59:59', 300); // tháng trước
    await ackedAt('A_LT', '2026-12-01 00:00:00', 300); // tháng sau
    const cancelled = await ackedAt('A_LT', '2026-11-11 08:00:00', 300);
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      cancelled.id,
    ]);
    await ackedAt('A_QL', '2026-11-12 08:00:00', 10);
    await ackedAt('B_CHU', '2026-11-12 08:00:00', 300);

    const body = (await late(tokens.A_CHU, '2026-11').expect(200))
      .body as LateAcksView;
    expect(body.month).toBe('2026-11');
    expect(body.staff).toEqual([
      {
        staffCode: 'LT',
        acknowledged: 3,
        late: 2,
        lateOrders: [
          {
            bookingCode: last.code,
            waitingSince: '2026-11-30 23:59:30',
            acknowledgedAt: '2026-12-01 00:02:50',
            waitedSeconds: 200,
          },
          {
            bookingCode: first.code,
            waitingSince: '2026-11-01 00:00:00',
            acknowledgedAt: '2026-11-01 00:01:01',
            waitedSeconds: 61,
          },
        ],
      },
      { staffCode: 'QL', acknowledged: 1, late: 0, lateOrders: [] },
    ]);
    const empty = (await late(tokens.A_CHU, '2026-09').expect(200))
      .body as LateAcksView;
    expect(empty.staff).toEqual([]);
  });
});
