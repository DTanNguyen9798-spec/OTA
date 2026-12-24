import { randomUUID } from 'node:crypto';
import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { runner } from 'node-pg-migrate';
import pg from 'pg';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

/**
 * Migration kênh nhắn tin (1797930000000): đổi danh sách `zalo`, `facebook` viết cứng sang
 * cờ `channels.is_messaging`. Số đối soát của dữ liệu đã có phải giữ nguyên khi chạy lên và
 * khi rollback.
 */
const MIGRATION = '1797930000000';
const HOTEL = '00000000-0000-4000-8000-00000000000a';
const dir = join(import.meta.dirname, '..', 'db', 'migrations');
// Rollback tới đúng trước migration này, kể cả khi sau này có migration mới hơn.
const sinceMigration = readdirSync(dir).filter(
  (f) => f.endsWith('.sql') && f.slice(0, MIGRATION.length) >= MIGRATION,
).length;

let database: TestDatabase;
let pool: pg.Pool;
let typeId: string;
let rooms: string[] = [];

const migrate = (direction: 'up' | 'down') =>
  runner({
    databaseUrl: database.url,
    dir,
    migrationsTable: 'pgmigrations',
    direction,
    count: sinceMigration,
    log: () => {},
  });

const past = (time: string) => new Date(`2026-11-15T${time}:00+07:00`);

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  await pool.query(`INSERT INTO hotels (id, name) VALUES ($1, 'A')`, [HOTEL]);
  await pool.query(
    `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
       service_fee_vnd, settlement_cycle, free_cancel_minutes)
     VALUES ($1, 'g2j', '2026-01-01', 1620, 3000, 'semi_monthly', 0),
            ($1, 'facebook', '2026-01-01', 500, 0, 'monthly', 60)`,
    [HOTEL],
  );
  typeId = (
    await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
      [HOTEL],
    )
  ).rows[0].id;
  // Mọi đơn cùng một khung giờ: tạo đủ phòng trước khi có dòng tồn phòng nào.
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     SELECT $1, $2, 'P' || n FROM generate_series(1, 300) n RETURNING id`,
    [HOTEL, typeId],
  );
  rooms = rows.map((r) => r.id);
}, 60_000);

afterAll(async () => {
  await database?.drop();
});

type End = 'stayed' | 'no_show' | 'cancelled' | 'reserved';

async function booking(
  channel: string,
  end: End,
  nonRefundable: boolean,
  paid: { booking?: number; extra?: number },
  cancelledBy: 'guest' | 'hotel' | null = null,
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, non_refundable,
       list_price_vnd, hotel_discount_vnd, channel_discount_vnd)
     VALUES ($1, $2, $3, 200000, 10000, 20000) RETURNING id`,
    [HOTEL, channel, nonRefundable],
  );
  const bookingId = rows[0].id;
  // Mỗi đơn một phòng riêng, lấy từ các phòng tạo sẵn ở beforeAll.
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [HOTEL, bookingId, typeId, rooms.pop(), past('19:00'), past('20:00')],
  );
  const stayId = stays[0].id;
  if (end === 'stayed') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
      [stayId, past('19:00')],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stayId, past('20:00')],
    );
  } else if (end === 'no_show') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [stayId],
    );
  }
  for (const [kind, amount] of Object.entries(paid)) {
    await pool.query(
      `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
       VALUES ($1, $2, $3, 'cash', $4, $5)`,
      [HOTEL, bookingId, kind, amount, randomUUID()],
    );
  }
  if (end === 'cancelled') {
    await pool.query(
      `UPDATE bookings SET status = 'cancelled', cancelled_at = $2, cancelled_by = $3
       WHERE id = $1`,
      [bookingId, past('19:01'), cancelledBy],
    );
  }
}

const snapshot = async () =>
  (
    await pool.query(
      `SELECT * FROM booking_settlement WHERE hotel_id = $1 ORDER BY booking_id`,
      [HOTEL],
    )
  ).rows;

const hasColumn = async () =>
  (
    await pool.query(
      `SELECT 1 FROM information_schema.columns
       WHERE table_name = 'channels' AND column_name = 'is_messaging'`,
    )
  ).rowCount === 1;

describe('migration kênh nhắn tin', () => {
  it('rollback rồi chạy lại: số đối soát của dữ liệu đã có không đổi', async () => {
    const channels = ['zalo', 'facebook', 'direct', 'walk_in', 'g2j', 'other'];
    const pays = [{}, { booking: 50_000 }, { extra: 20_000 }];
    let count = 0;
    for (const channel of channels) {
      // Kênh app Khách và tại quầy không nhận đơn không hoàn tiền.
      const own = channel === 'direct' || channel === 'walk_in';
      for (const end of [
        'stayed',
        'no_show',
        'cancelled',
        'reserved',
      ] as const) {
        for (const nonRefundable of own ? [false] : [false, true]) {
          for (const paid of pays) {
            await booking(channel, end, nonRefundable, paid);
            count++;
          }
        }
      }
      for (const by of ['hotel', 'guest'] as const) {
        await booking(channel, 'cancelled', !own, {}, by);
        await booking(channel, 'cancelled', !own, { booking: 50_000 }, by);
        count += 2;
      }
    }
    const before = await snapshot();
    expect(before).toHaveLength(count);
    // Có đủ các trạng thái để so sánh mang nghĩa.
    expect(new Set(before.map((r: { state: string }) => r.state))).toEqual(
      new Set(['open', 'counted', 'not_counted', 'needs_review']),
    );

    await migrate('down');
    expect(await hasColumn()).toBe(false);
    expect(await snapshot()).toEqual(before);
    // Bản cũ của trigger vẫn chạy được sau rollback.
    await pool.query(
      `UPDATE channels SET name = 'Zalo OA' WHERE code = 'zalo'`,
    );
    await expect(
      pool.query("UPDATE channels SET code = 'zalo2' WHERE code = 'zalo'"),
    ).rejects.toThrow(/ma kenh khong doi duoc/);

    await migrate('up');
    expect(await hasColumn()).toBe(true);
    expect(await snapshot()).toEqual(before);
    const { rows } = await pool.query<{ code: string }>(
      'SELECT code FROM channels WHERE is_messaging ORDER BY code',
    );
    expect(rows.map((r) => r.code)).toEqual(['facebook', 'zalo']);
  });

  it('kênh nhắn tin mới ra số giống Zalo; kênh mới mặc định không phải kênh nhắn tin', async () => {
    await pool.query(
      `INSERT INTO channels (code, name, is_messaging) VALUES ('tiktok', 'TikTok', true)`,
    );
    await pool.query(
      `INSERT INTO channels (code, name) VALUES ('traveloka', 'Traveloka')`,
    );
    const { rows } = await pool.query<{ is_messaging: boolean }>(
      `SELECT is_messaging FROM channels WHERE code = 'traveloka'`,
    );
    expect(rows[0].is_messaging).toBe(false);

    // Cùng một bộ đơn cho mỗi kênh, chỉ lấy đơn vừa tạo.
    const numbers = async (channel: string) => {
      const { rows: since } = await pool.query<{ t: Date }>(
        'SELECT clock_timestamp() AS t',
      );
      for (const end of ['stayed', 'no_show', 'cancelled'] as const) {
        for (const nonRefundable of [false, true]) {
          for (const paid of [{}, { booking: 50_000 }, { extra: 20_000 }]) {
            await booking(channel, end, nonRefundable, paid);
          }
        }
      }
      const { rows: lines } = await pool.query(
        `SELECT s.state, s.settle_on, s.commission_base_vnd, s.hotel_collected_vnd,
           s.extra_collected_vnd, s.commission_vnd, s.service_fee_vnd,
           s.channel_net_vnd, s.invoice_total_vnd
         FROM booking_settlement s JOIN bookings b ON b.id = s.booking_id
         WHERE s.hotel_id = $1 AND s.channel_code = $2 AND b.created_at >= $3
         ORDER BY b.created_at, b.id`,
        [HOTEL, channel, since[0].t],
      );
      expect(lines).toHaveLength(18);
      return lines;
    };
    const zalo = await numbers('zalo');
    expect(await numbers('tiktok')).toEqual(zalo);
    // Kênh thường ra số khác: đơn không hoàn tiền chưa thu vẫn tính.
    expect(await numbers('traveloka')).not.toEqual(zalo);
  });
});
