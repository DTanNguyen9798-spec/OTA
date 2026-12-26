import type { DatabaseService } from '../src/database/database.service.js';
import { ChannelReportService } from '../src/settlement/channel-report.service.js';
import {
  leftBetween,
  settlementOf,
} from '../src/settlement/settlement-candidates.js';
import type { StaffUser } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Hai múi giờ xa nhất hai phía và giờ Việt Nam: ngày ra theo giờ khách sạn có thể lệch ngày UTC.
const ZONES = ['Asia/Ho_Chi_Minh', 'Pacific/Kiritimati', 'Etc/GMT+12'];

let database: TestDatabase;

beforeAll(async () => {
  database = await createTestDatabase();
  for (const [i, zone] of ZONES.entries()) {
    const { rows } = await database.pool.query<{ hotel: string; type: string }>(
      `WITH h AS (INSERT INTO hotels (name, code, timezone) VALUES ($1, $1, $2) RETURNING id)
       INSERT INTO room_types (hotel_id, code, name) SELECT id, 'DOI', 'Doi' FROM h
       RETURNING hotel_id AS hotel, id AS type`,
      [`KS${i}`, zone],
    );
    const { hotel, type } = rows[0];
    await database.pool.query(
      `INSERT INTO rooms (hotel_id, room_type_id, code)
       SELECT $1, $2, 'P' || g FROM generate_series(1, 5) g`,
      [hotel, type],
    );
    // Lượt ra ngay sát hai đầu kỳ theo giờ khách sạn; đơn nhiều lượt vắt qua kỳ, có lượt cách
    // xa nhau cả tháng.
    const bookings = [
      ['2027-02-28 23:59:59'],
      ['2027-03-01 00:00:00'],
      ['2027-03-15 23:59:59'],
      ['2027-03-16 00:00:00'],
      ['2027-02-10 12:00:00', '2027-03-15 23:59:59'],
      ['2027-03-10 12:00:00', '2027-03-20 12:00:00'],
      ['2027-03-05 12:00:00', '2027-03-06 12:00:00'],
    ];
    for (const ends of bookings) {
      const { rows: created } = await database.pool.query<{ id: string }>(
        `INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'g2j') RETURNING id`,
        [hotel],
      );
      for (const end of ends) {
        await database.pool.query(
          `INSERT INTO booking_rooms
             (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
           SELECT $1, $2, $3, 'hour', e - interval '2 hours', e
           FROM (SELECT $4::timestamp AT TIME ZONE $5 AS e) x`,
          [hotel, created[0].id, type, end, zone],
        );
      }
    }
  }
}, 120_000);

afterAll(() => database?.drop());

it('lọc trước theo ngày ra cho đúng các đơn như đọc thẳng cả view', async () => {
  const { rows: hotels } = await database.pool.query<{ id: string }>(
    'SELECT id FROM hotels',
  );
  expect(hotels).toHaveLength(ZONES.length);
  for (const { id } of hotels) {
    const params = [id, '2027-03-01', '2027-03-15'];
    const filter = 's.settle_on BETWEEN $2::date AND $3::date';
    const { rows: direct } = await database.pool.query(
      `SELECT * FROM booking_settlement s
       WHERE s.hotel_id = $1 AND ${filter} ORDER BY booking_id`,
      params,
    );
    const { rows: picked } = await database.pool.query(
      `SELECT s.* FROM ${settlementOf(
        `SELECT DISTINCT booking_id FROM (${leftBetween('$2::date', '$3::date')}) l`,
      )} WHERE ${filter} ORDER BY s.booking_id`,
      params,
    );
    expect(direct).toHaveLength(4);
    expect(picked).toEqual(direct);
  }
});

// [giờ xác nhận, giờ ra hẹn, cách kết thúc, giờ trả thật]: theo giờ khách sạn, kỳ 01–15/03.
const ENDED: [
  string,
  string,
  'checked_out' | 'no_show' | 'cancelled',
  string?,
][] = [
  // Hẹn ra trong kỳ, trả thật sang kỳ sau; và ngược lại, trả sớm nên lùi về trong kỳ.
  ['2027-02-01 08:00', '2027-03-15 22:00', 'checked_out', '2027-03-20 09:00'],
  ['2027-02-01 08:00', '2027-03-16 06:00', 'checked_out', '2027-03-15 23:59'],
  ['2027-02-01 08:00', '2027-03-10 12:00', 'no_show'],
  ['2027-02-01 08:00', '2027-03-11 12:00', 'cancelled'],
  // Xác nhận trong kỳ, ra ngoài kỳ rất xa: chỉ có ở phần ghi nhận của báo cáo kênh.
  ['2027-03-01 00:00', '2027-05-10 12:00', 'checked_out', '2027-05-10 12:00'],
  ['2027-03-15 23:59', '2027-05-11 12:00', 'no_show'],
  ['2027-03-05 08:00', '2027-05-12 12:00', 'cancelled'],
  // Sát ngoài hai đầu kỳ.
  ['2027-02-28 23:59', '2027-05-13 12:00', 'checked_out', '2027-05-13 12:00'],
  ['2027-03-16 00:00', '2027-05-14 12:00', 'checked_out', '2027-05-14 12:00'],
];

it('đơn huỷ, không đến, trả lệch giờ hẹn: đối soát và báo cáo kênh đúng như cả view', async () => {
  const { pool } = database;
  const { rows: hotels } = await pool.query<{
    id: string;
    zone: string;
    type: string;
  }>(
    `SELECT h.id, h.timezone AS zone, t.id AS type
     FROM hotels h JOIN room_types t ON t.hotel_id = h.id`,
  );
  const ofPeriod = 's.settle_on BETWEEN $2::date AND $3::date';
  for (const { id, zone, type } of hotels) {
    for (const [i, [confirmed, ends, end, left]] of ENDED.entries()) {
      const { rows: made } = await pool.query<{ id: string }>(
        `INSERT INTO bookings (hotel_id, channel_code, confirmed_at, list_price_vnd,
           hotel_discount_vnd, channel_discount_vnd, free_cancel_minutes)
         VALUES ($1, 'ez_agoda', $2::timestamp AT TIME ZONE $3, 200000, 0, 0, 60) RETURNING id`,
        [id, confirmed, zone],
      );
      const { rows: stay } = await pool.query<{ id: string }>(
        `WITH r AS (INSERT INTO rooms (hotel_id, room_type_id, code)
           VALUES ($1, $3, $6) RETURNING id)
         INSERT INTO booking_rooms
           (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
         SELECT $1, $2, $3, r.id, 'hour', e - interval '2 hours', e
         FROM r, (SELECT $4::timestamp AT TIME ZONE $5 AS e) x RETURNING id`,
        [id, made[0].id, type, ends, zone, `R${i}`],
      );
      if (end === 'cancelled') {
        await pool.query(
          `UPDATE bookings SET status = 'cancelled', cancelled_at = confirmed_at WHERE id = $1`,
          [made[0].id],
        );
      } else if (end === 'no_show') {
        await pool.query(
          `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
          [stay[0].id],
        );
      } else {
        await pool.query(
          `UPDATE booking_rooms SET status = 'checked_in',
             checked_in_at = LEAST(starts_at,
               $2::timestamp AT TIME ZONE $3 - interval '1 hour') WHERE id = $1`,
          [stay[0].id, left, zone],
        );
        await pool.query(
          `UPDATE booking_rooms SET status = 'checked_out',
             checked_out_at = $2::timestamp AT TIME ZONE $3 WHERE id = $1`,
          [stay[0].id, left, zone],
        );
      }
    }

    const params = [id, '2027-03-01', '2027-03-15'];
    const { rows: direct } = await pool.query(
      `SELECT * FROM booking_settlement s
       WHERE s.hotel_id = $1 AND s.channel_code = 'ez_agoda' AND ${ofPeriod}
       ORDER BY booking_id`,
      params,
    );
    const { rows: picked } = await pool.query(
      `SELECT s.* FROM ${settlementOf(
        `SELECT DISTINCT booking_id FROM (${leftBetween('$2::date', '$3::date')}) l`,
      )} WHERE s.channel_code = 'ez_agoda' AND ${ofPeriod} ORDER BY s.booking_id`,
      params,
    );
    expect(direct).toHaveLength(3);
    expect(picked).toEqual(direct);

    // Đếm thẳng từ view, không lọc trước: số đơn báo cáo đưa vào mỗi bên phải bằng số này.
    const { rows: whole } = await pool.query<{
      state: string;
      rec: number;
      settled: number;
    }>(
      `SELECT s.state,
         count(*) FILTER (WHERE (b.confirmed_at AT TIME ZONE $4)::date
           BETWEEN $2::date AND $3::date)::int AS rec,
         count(*) FILTER (WHERE ${ofPeriod})::int AS settled
       FROM booking_settlement s JOIN bookings b ON b.id = s.booking_id
       WHERE s.hotel_id = $1 AND s.channel_code = 'ez_agoda' GROUP BY s.state`,
      [...params, zone],
    );
    const of = (state: string) =>
      whole.find((w) => w.state === state) ?? { rec: 0, settled: 0 };
    const db = {
      query: async (sql: string, values: unknown[]) =>
        (await pool.query(sql, values)).rows,
    } as unknown as DatabaseService;
    const report = await new ChannelReportService(db).report(
      { hotelId: id } as StaffUser,
      { from: params[1], to: params[2] },
    );
    const agoda = report.channels.find((c) => c.channelCode === 'ez_agoda');
    expect(whole.reduce((n, w) => n + w.rec, 0)).toBe(3);
    for (const state of ['counted', 'not_counted', 'needs_review']) {
      expect(of(state)).toMatchObject({ rec: 1, settled: 1 });
    }
    expect(agoda?.recorded).toMatchObject({
      bookings: of('counted').rec,
      notCounted: of('not_counted').rec,
      needsReview: of('needs_review').rec,
      open: 0,
    });
    // Kênh chưa khai điều khoản nên đơn tính được nằm ở "thiếu điều khoản".
    expect(agoda?.settled).toMatchObject({
      missingTerms: of('counted').settled,
      needsReview: of('needs_review').settled,
      open: 0,
    });
  }
}, 60_000);
