import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

let database: TestDatabase;

beforeAll(async () => {
  database = await createTestDatabase();
}, 60_000);

afterAll(async () => {
  await database?.drop();
});

describe('dữ liệu mẫu (db/seeds/dev.sql)', () => {
  it('chạy lại không tạo trùng; mỗi hạng của khách sạn mẫu có giá ảo', async () => {
    const sql = await readFile(
      join(import.meta.dirname, '..', 'db', 'seeds', 'dev.sql'),
      'utf8',
    );
    await database.pool.query(sql);
    await database.pool.query(sql);
    const { rows } = await database.pool.query<{
      code: string;
      hour: string;
      night: string;
    }>(
      `SELECT rt.code, rr.hour_first_vnd AS hour, rr.night_vnd AS night
       FROM room_types rt LEFT JOIN room_type_rates rr ON rr.room_type_id = rt.id
       ORDER BY rt.sort_order`,
    );
    expect(rows).toEqual([
      { code: 'STANDARD', hour: '150000', night: '300000' },
      { code: 'DELUXE', hour: '200000', night: '400000' },
      { code: 'LUXURY', hour: '280000', night: '550000' },
    ]);
  });
});
