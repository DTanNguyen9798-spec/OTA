import {
  leftBetween,
  settlementOf,
} from '../src/settlement/settlement-candidates.js';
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
