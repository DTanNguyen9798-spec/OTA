import { Logger } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { DatabaseModule } from '../src/database/database.module.js';
import { DatabaseService } from '../src/database/database.service.js';
import { OutboxModule } from '../src/outbox/outbox.module.js';
import { OutboxWorker } from '../src/outbox/outbox.worker.js';
import { createTcpProxy, TcpProxy } from './support/tcp-proxy.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const HOTEL = '00000000-0000-4000-8000-00000000000a';

let database: TestDatabase;
let proxy: TcpProxy;

/** App đi qua proxy; `database.pool` đi thẳng, đóng vai các tiến trình khác. */
const build = async () => {
  process.env.DATABASE_URL = proxy.url;
  const app = await Test.createTestingModule({
    imports: [DatabaseModule, OutboxModule],
  }).compile();
  return { app, db: app.get(DatabaseService), worker: app.get(OutboxWorker) };
};

const addBooking = async () => {
  const { rows } = await database.pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'direct') RETURNING id`,
    [HOTEL],
  );
  return rows[0].id;
};

async function elapsed(work: Promise<unknown>): Promise<number> {
  const start = performance.now();
  await work;
  return performance.now() - start;
}
const failure = (work: Promise<unknown>) =>
  work.then(
    () => null,
    (error: unknown) => error,
  );

beforeAll(async () => {
  database = await createTestDatabase();
}, 60_000);
afterAll(() => database?.drop());

beforeEach(async () => {
  vi.spyOn(Logger.prototype, 'error').mockImplementation(() => {});
  vi.spyOn(console, 'error').mockImplementation(() => {});
  await database.clear();
  await database.pool.query(`INSERT INTO hotels (id, name) VALUES ($1, 'A')`, [
    HOTEL,
  ]);
  proxy = await createTcpProxy(database.url);
});
afterEach(async () => {
  vi.restoreAllMocks();
  await proxy.close();
});

describe('kết nối PostgreSQL đứt ngầm', () => {
  it('worker gửi lại được đơn trong vài giây sau khi mạng có lại', async () => {
    const { app, worker } = await build();
    const received: string[] = [];
    worker.start(async (event) => void received.push(event.bookingId));
    const before = await addBooking();
    await vi.waitFor(() => expect(received).toEqual([before]), 5_000);

    proxy.cut();
    // Đủ lâu để cả 4 vòng đều đã gửi truy vấn vào đường truyền chết.
    await new Promise((resolve) => setTimeout(resolve, 2_000));
    const during = await addBooking();
    proxy.restore();
    await vi.waitFor(() => expect(received).toEqual([before, during]), 7_000);
    await app.close();
  }, 30_000);

  it('đóng app khi mạng đang đứt không treo', async () => {
    const { app, worker } = await build();
    let sent = false;
    worker.start(async () => void (sent = true));
    await addBooking();
    await vi.waitFor(() => expect(sent).toBe(true), 5_000);
    proxy.cut();
    await new Promise((resolve) => setTimeout(resolve, 1_500));
    expect(await elapsed(app.close())).toBeLessThan(8_000);
  }, 30_000);

  it('đóng app khi mọi kết nối đang rảnh đều đã chết không treo', async () => {
    const { app, db } = await build();
    await Promise.all([db.query('SELECT 1'), db.query('SELECT 1')]);
    proxy.cut();
    expect(await elapsed(app.close())).toBeLessThan(3_000);
  }, 30_000);

  it('mở kết nối mới khi mạng đang đứt thì báo lỗi sớm, có mạng lại thì dùng được', async () => {
    const { app, db } = await build();
    proxy.cut();
    let error: unknown;
    const waited = await elapsed(
      failure(db.query('SELECT 1')).then((e) => (error = e)),
    );
    expect(error).toBeInstanceOf(Error);
    expect(waited).toBeLessThan(7_000);
    proxy.restore();
    expect(await db.query('SELECT 1 AS one')).toEqual([{ one: 1 }]);
    await app.close();
  }, 30_000);

  it('transaction quá hạn: báo lỗi, bỏ kết nối, PostgreSQL tự nhả khoá', async () => {
    const { app, db } = await build();
    const id = await addBooking();
    const pids: number[] = [];
    const error = await failure(
      db.transaction(async (tx) => {
        const { rows } = await tx.query<{ pid: number }>(
          `SELECT pg_backend_pid() AS pid FROM bookings WHERE id = $1 FOR UPDATE`,
          [id],
        );
        pids.push(rows[0].pid);
        proxy.cut();
        await tx.query(`UPDATE bookings SET status = 'cancelled'`);
      }),
    );
    expect(error).toBeInstanceOf(Error);
    expect(pids).toHaveLength(1); // không tự chạy lại

    proxy.restore();
    // Kết nối kế tiếp phải là kết nối mới, không phải cái đang dở transaction.
    const [{ pid }] = await db.query<{ pid: number }>(
      'SELECT pg_backend_pid() AS pid',
    );
    expect(pid).not.toBe(pids[0]);
    // Phía PostgreSQL không hề biết app đã bỏ đi, vẫn phải tự huỷ và nhả khoá dòng booking.
    await vi.waitFor(
      async () => {
        const { rows } = await database.pool.query(
          'SELECT status FROM bookings WHERE id = $1 FOR UPDATE SKIP LOCKED',
          [id],
        );
        expect(rows).toEqual([{ status: 'confirmed' }]);
      },
      { timeout: 7_000, interval: 200 },
    );
    await app.close();
  }, 30_000);
});

describe('mạng vẫn thông nhưng truy vấn quá lâu', () => {
  it('PostgreSQL tự huỷ câu lệnh, kết nối trả về pool vẫn sạch', async () => {
    const { app, db } = await build();
    const pids: number[] = [];
    const error = await failure(
      db.transaction(async (tx) => {
        const { rows } = await tx.query<{ pid: number }>(
          'SELECT pg_backend_pid() AS pid',
        );
        pids.push(rows[0].pid);
        await tx.query(`UPDATE hotels SET name = 'B'`);
        await tx.query('SELECT pg_sleep(20)');
      }),
    );
    expect(error).toMatchObject({ code: '57014' });
    // Cùng kết nối, đã ROLLBACK: không còn transaction dở, không lẫn kết quả câu trước.
    expect(
      await db.query(
        `SELECT pg_backend_pid() AS pid, name, now() = statement_timestamp() AS fresh FROM hotels`,
      ),
    ).toEqual([{ pid: pids[0], name: 'A', fresh: true }]);
    await app.close();
  }, 30_000);
});
