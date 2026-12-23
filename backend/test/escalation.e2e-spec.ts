import { randomBytes, randomUUID } from 'node:crypto';
import { Logger } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { AlertCoreModule } from '../src/alert/alert-core.module.js';
import { alertContactContext } from '../src/alert/alert-contact.service.js';
import {
  ALERT_PROVIDER,
  renderBookingWaiting,
  type SendResult,
} from '../src/alert/alert-provider.js';
import {
  ALERT_CONFIG,
  type AlertConfig,
  DEFAULT_ALERT_CONFIG,
} from '../src/alert/alert.config.js';
import { FakeAlertProvider } from '../src/alert/fake-alert.provider.js';
import { FIELD_KEYS_ENV, FieldCrypto } from '../src/crypto/field-crypto.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { EscalationWorker } from '../src/notification/escalation.worker.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Khoá chỉ sống trong test này.
const KEYS = `1:${randomBytes(32).toString('base64')}`;
const NICKNAME = 'Meo Hoang Xyzq';
const PHONES = ['+84901234567', '+84912345678'];
const DIGITS = ['901234567', '912345678'];

interface Hotel {
  id: string;
  code: string;
  staffId: string;
  standard: string;
  contacts: string[];
}

let database: TestDatabase;
let pool: pg.Pool;
let a: Hotel;
let provider: FakeAlertProvider;
let modules: TestingModule[] = [];

async function buildWorker(
  fake: FakeAlertProvider | null,
  config: Partial<AlertConfig> = {},
): Promise<EscalationWorker> {
  const moduleRef = await Test.createTestingModule({
    imports: [DatabaseModule, AlertCoreModule],
    providers: [EscalationWorker],
  })
    .overrideProvider(ALERT_CONFIG)
    .useValue({
      ...DEFAULT_ALERT_CONFIG,
      provider: fake ? 'fake' : 'none',
      // Test không chờ thật: thử lại ngay, hết giờ chờ sau 300 ms.
      retryDelaySeconds: 0,
      sendTimeoutMs: 300,
      ...config,
    })
    .overrideProvider(ALERT_PROVIDER)
    .useValue(fake)
    .compile();
  modules.push(moduleRef);
  return moduleRef.get(EscalationWorker);
}

async function addHotel(code: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash)
     VALUES ($1, 'CHU', 'Chu', 'owner', 'x') RETURNING id`,
    [id],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [id],
  );
  await pool.query(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     SELECT $1, $2, n::text FROM generate_series(1, 100) AS n`,
    [id, types.rows[0].id],
  );
  return {
    id,
    code,
    staffId: staff.rows[0].id,
    standard: types.rows[0].id,
    contacts: [],
  };
}

async function addContact(hotel: Hotel, phone: string): Promise<string> {
  const id = randomUUID();
  const sealed = new FieldCrypto(KEYS).encrypt(
    phone,
    alertContactContext(hotel.id, id),
  );
  await pool.query(
    `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
     VALUES ($1, $2, 'Quay', $3, $4, $5)`,
    [id, hotel.id, sealed, phone.slice(-3), hotel.staffId],
  );
  hotel.contacts.push(id);
  return id;
}

const enable = (
  hotel: Hotel,
  dailyLimit: number | null = null,
  at = '1 hour',
) =>
  pool.query(
    `INSERT INTO hotel_alert_settings (hotel_id, enabled_at, daily_limit)
     VALUES ($1, now() - $2::interval, $3)
     ON CONFLICT (hotel_id) DO UPDATE
       SET enabled_at = EXCLUDED.enabled_at, daily_limit = EXCLUDED.daily_limit`,
    [hotel.id, at, dailyLimit],
  );

/** Đơn khách đặt, đã xác nhận, đang chờ nhận. Giờ ra sau `endsInMinutes` phút. */
async function guestOrder(hotel: Hotel, endsInMinutes = 115): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, needs_ack)
     VALUES ($1, 'direct', $2, 'confirmed', true) RETURNING id`,
    [hotel.id, NICKNAME],
  );
  await pool.query(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, 'hour', now() - interval '5 minutes',
       now() + make_interval(mins => $4))`,
    [hotel.id, rows[0].id, hotel.standard, endsInMinutes],
  );
  return rows[0].id;
}

/** Không chờ 60 giây thật: lùi giờ hẹn. */
const makeDue = (ago = '1 second') =>
  pool.query(
    `UPDATE booking_acks SET escalate_at = now() - $1::interval WHERE status = 'waiting'`,
    [ago],
  );

const acknowledge = (hotel: Hotel, bookingId: string) =>
  pool.query(
    `UPDATE booking_acks SET status = 'acknowledged', acknowledged_at = now(),
       acknowledged_by = $2 WHERE booking_id = $1`,
    [bookingId, hotel.staffId],
  );

async function messages(bookingId?: string) {
  const { rows } = await pool.query<{
    bookingId: string;
    contactId: string;
    status: string;
    attempts: number;
    errorCode: string | null;
  }>(
    `SELECT booking_id AS "bookingId", contact_id AS "contactId", status, attempts,
       error_code AS "errorCode"
     FROM alert_messages WHERE $1::uuid IS NULL OR booking_id = $1
     ORDER BY created_at, contact_id`,
    [bookingId ?? null],
  );
  return rows;
}
const statuses = async (bookingId?: string) =>
  (await messages(bookingId)).map((m) => m.status).sort();

const respondWith = (result: SendResult) => {
  provider.respond = () => Promise.resolve(result);
};

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  process.env[FIELD_KEYS_ENV] = KEYS;
}, 60_000);

afterAll(async () => {
  for (const moduleRef of modules) await moduleRef.close();
  await database?.drop();
});

beforeEach(async () => {
  await database.clear();
  a = await addHotel('KSA');
  await addContact(a, PHONES[0]);
  await addContact(a, PHONES[1]);
  provider = new FakeAlertProvider();
});

afterEach(async () => {
  vi.restoreAllMocks();
  for (const moduleRef of modules) await moduleRef.close();
  modules = [];
});

describe('mac dinh tat', () => {
  it('ALERT_PROVIDER=none: worker khong chay, khong lap tin', async () => {
    const worker = await buildWorker(null);
    worker.start();
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await expect(worker.runOnce()).rejects.toThrow('ALERT_PROVIDER');
    expect(await messages()).toEqual([]);
    const { rows } = await pool.query(
      'SELECT escalated_at FROM booking_acks WHERE booking_id = $1',
      [bookingId],
    );
    expect(rows[0].escalated_at).toBeNull();
  });

  it('khach san chua bat: xet xong, khong lap tin, bat sau cung khong nhan muon', async () => {
    const worker = await buildWorker(provider);
    const bookingId = await guestOrder(a);
    await makeDue();
    expect(await worker.runOnce()).toEqual({ lost: 0, planned: 0, sent: 0 });
    // Có dòng cấu hình nhưng enabled_at NULL cũng là tắt.
    await pool.query(
      'INSERT INTO hotel_alert_settings (hotel_id) VALUES ($1)',
      [a.id],
    );
    const second = await guestOrder(a);
    await makeDue();
    expect(await worker.runOnce()).toMatchObject({ planned: 0, sent: 0 });
    await enable(a, null, '1 day');
    expect(await worker.runOnce()).toMatchObject({ planned: 0, sent: 0 });
    const { rows } = await pool.query(
      `SELECT 1 FROM booking_acks WHERE booking_id = ANY($1) AND escalated_at IS NOT NULL`,
      [[bookingId, second]],
    );
    expect(rows).toHaveLength(2);
    expect(provider.sent).toEqual([]);
  });
});

describe('gui tin', () => {
  it('quá 60 giay chua ai nhan: moi so mot tin, dung mau, dung so', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    expect(await worker.runOnce()).toMatchObject({ planned: 0, sent: 0 });
    await makeDue();
    expect(await worker.runOnce()).toEqual({ lost: 0, planned: 2, sent: 2 });
    expect(await worker.runOnce()).toEqual({ lost: 0, planned: 0, sent: 0 });
    expect(await statuses(bookingId)).toEqual(['accepted', 'accepted']);

    const { rows } = await pool.query<{ code: string; since: string }>(
      `SELECT b.code, to_char(k.waiting_since AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI') AS since
       FROM bookings b JOIN booking_acks k ON k.booking_id = b.id WHERE b.id = $1`,
      [bookingId],
    );
    expect(provider.sent.map((m) => m.to).sort()).toEqual(PHONES);
    for (const message of provider.sent) {
      expect(message).toMatchObject({
        template: 'booking_waiting',
        params: {
          hotelCode: 'KSA',
          bookingCode: rows[0].code,
          waitingSince: rows[0].since,
        },
      });
    }
    const { rows: stored } = await pool.query(
      `SELECT provider, provider_message_id, attempts, finished_at IS NOT NULL AS finished
       FROM alert_messages`,
    );
    expect(stored).toEqual([
      expect.objectContaining({
        provider: 'fake',
        attempts: 1,
        finished: true,
      }),
      expect.objectContaining({
        provider: 'fake',
        attempts: 1,
        finished: true,
      }),
    ]);
  });

  it('da nhan, da huy, het han, don quay tu tao, so da xoa: khong gui', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const acked = await guestOrder(a);
    await acknowledge(a, acked);
    const cancelled = await guestOrder(a);
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      cancelled,
    ]);
    await pool.query(
      `INSERT INTO bookings (hotel_id, channel_code, status) VALUES ($1, 'direct', 'confirmed')`,
      [a.id],
    );
    await makeDue();
    expect(await worker.runOnce()).toMatchObject({ planned: 0, sent: 0 });

    // Không còn số nào đang dùng.
    await pool.query(
      `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
         removed_at = now(), removed_by = $1`,
      [a.staffId],
    );
    await guestOrder(a);
    await makeDue();
    expect(await worker.runOnce()).toMatchObject({ planned: 0, sent: 0 });
    expect(provider.sent).toEqual([]);
  });

  it('Q6: qua gio ra thi khong nhan; he thong ngung lau nhung chua qua gio ra thi van nhan', async () => {
    const worker = await buildWorker(provider);
    await enable(a, null, '1 day');
    const ended = await guestOrder(a, -1);
    const late = await guestOrder(a, 30);
    await makeDue('3 hours');
    expect(await worker.runOnce()).toMatchObject({ planned: 2, sent: 2 });
    expect(await messages(ended)).toEqual([]);
    expect(await statuses(late)).toEqual(['accepted', 'accepted']);
  });

  it('khach san khac khong dung so cua nhau', async () => {
    const worker = await buildWorker(provider);
    const b = await addHotel('KSB');
    await enable(a);
    await enable(b);
    const bookingId = await guestOrder(b);
    await makeDue();
    expect(await worker.runOnce()).toMatchObject({ planned: 0 });
    expect(await messages(bookingId)).toEqual([]);
  });
});

describe('test 4: nhan sau khi lap tin, truoc khi gui', () => {
  it.each([
    ['nhan don', 'acknowledged'],
    ['huy don', 'closed'],
    ['tat tinh nang', 'disabled'],
    ['xoa so', 'contact_removed'],
  ])('%s thi skipped', async (action, reason) => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    expect(await worker.planDue()).toBe(2);
    expect(await statuses(bookingId)).toEqual(['pending', 'pending']);
    if (action === 'nhan don') await acknowledge(a, bookingId);
    if (action === 'huy don') {
      await pool.query(
        `UPDATE bookings SET status = 'cancelled' WHERE id = $1`,
        [bookingId],
      );
    }
    if (action === 'tat tinh nang') {
      await pool.query(
        'UPDATE hotel_alert_settings SET enabled_at = NULL WHERE hotel_id = $1',
        [a.id],
      );
    }
    if (action === 'xoa so') {
      await pool.query(
        `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
           removed_at = now(), removed_by = $1`,
        [a.staffId],
      );
    }
    expect(await worker.sendDue()).toBe(0);
    expect(await messages(bookingId)).toEqual([
      expect.objectContaining({ status: 'skipped', errorCode: reason }),
      expect.objectContaining({ status: 'skipped', errorCode: reason }),
    ]);
    expect(provider.sent).toEqual([]);
  });

  it('tat dung luc worker dang doi khoa han muc: khong gui them tin nao', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    expect(await worker.planDue()).toBe(2);
    // Quầy bấm Tắt: giữ khoá dòng cài đặt, chưa commit. Worker đọc trạng thái đơn vẫn thấy
    // đang bật, rồi phải chờ khoá ở bước đếm hạn mức.
    const desk = await pool.connect();
    try {
      await desk.query('BEGIN');
      await desk.query(
        'UPDATE hotel_alert_settings SET enabled_at = NULL WHERE hotel_id = $1',
        [a.id],
      );
      const sending = worker.sendDue();
      for (let i = 0; i < 200; i++) {
        const { rows } = await pool.query<{ n: number }>(
          `SELECT count(*)::int AS n FROM pg_stat_activity
           WHERE datname = current_database() AND wait_event_type = 'Lock'`,
        );
        if (rows[0].n > 0) break;
        await new Promise((resolve) => setTimeout(resolve, 25));
      }
      await desk.query('COMMIT');
      expect(await sending).toBe(0);
    } finally {
      desk.release();
    }
    expect(provider.sent).toEqual([]);
    expect(await messages(bookingId)).toEqual([
      expect.objectContaining({ status: 'skipped', errorCode: 'disabled' }),
      expect.objectContaining({ status: 'skipped', errorCode: 'disabled' }),
    ]);
  });
});

describe('test 5: hai worker song song', () => {
  it('moi so nhan dung mot tin cho moi don', async () => {
    const one = await buildWorker(provider);
    const two = await buildWorker(provider);
    await enable(a, 1000);
    const bookings: string[] = [];
    for (let i = 0; i < 15; i++) bookings.push(await guestOrder(a));
    await makeDue();
    for (let round = 0; round < 3; round++) {
      await Promise.all([one.runOnce(), two.runOnce(), one.runOnce()]);
    }
    const sent = provider.sent.map((m) => `${m.params.bookingCode}|${m.to}`);
    expect(sent).toHaveLength(30);
    expect(new Set(sent).size).toBe(30);
    expect(new Set(provider.sent.map((m) => m.messageId)).size).toBe(30);
    expect(await statuses()).toEqual(Array(30).fill('accepted'));
  });
});

describe('test 6: worker chet', () => {
  it('chet khi tin con pending: worker khac gui tiep', async () => {
    const dead = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    expect(await dead.planDue()).toBe(2);
    const other = await buildWorker(provider);
    expect(await other.runOnce()).toMatchObject({ planned: 0, sent: 2 });
    expect(await statuses(bookingId)).toEqual(['accepted', 'accepted']);
  });

  it('chet sau khi da sang sending: thanh unknown, khong gui lai', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.planDue();
    // Một tin mất worker từ 31 giây trước, một tin đang gửi bình thường.
    await pool.query(
      `UPDATE alert_messages SET status = 'sending', attempts = 1, provider = 'fake',
         sending_at = now() - CASE WHEN contact_id = $1 THEN interval '31 seconds'
           ELSE interval '1 second' END`,
      [a.contacts[0]],
    );
    expect(await worker.runOnce()).toEqual({ lost: 1, planned: 0, sent: 0 });
    expect(await worker.runOnce()).toEqual({ lost: 0, planned: 0, sent: 0 });
    const byContact = Object.fromEntries(
      (await messages(bookingId)).map((m) => [m.contactId, m]),
    );
    expect(byContact[a.contacts[0]]).toMatchObject({
      status: 'unknown',
      errorCode: 'worker_lost',
    });
    expect(byContact[a.contacts[1]]).toMatchObject({ status: 'sending' });
    expect(provider.sent).toEqual([]);
    // unknown không bao giờ quay lại pending.
    await expect(
      pool.query(
        `UPDATE alert_messages SET status = 'pending' WHERE status = 'unknown'`,
      ),
    ).rejects.toThrow('Tin bao lai khong duoc chuyen');
  });
});

describe('test 7: het gio cho, tu choi', () => {
  beforeEach(async () => {
    // Một số cho dễ đếm.
    await pool.query(
      `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
         removed_at = now(), removed_by = $2 WHERE id = $1`,
      [a.contacts[1], a.staffId],
    );
    await enable(a);
  });

  it('het gio cho: unknown, khong goi lan hai', async () => {
    const worker = await buildWorker(provider);
    // Treo mãi, lờ cả signal.
    provider.respond = () => new Promise<never>(() => {});
    await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    await worker.runOnce();
    expect(provider.sent).toHaveLength(1);
    expect(await messages()).toEqual([
      expect.objectContaining({
        status: 'unknown',
        errorCode: 'timeout',
        attempts: 1,
      }),
    ]);
  });

  it('nem loi hoac tra ket qua la: unknown', async () => {
    const worker = await buildWorker(provider);
    provider.respond = () => Promise.reject(new Error('mang dut'));
    await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    provider.respond = () => Promise.resolve({} as SendResult);
    await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    await worker.runOnce();
    expect(provider.sent).toHaveLength(2);
    expect((await messages()).map((m) => m.errorCode ?? '').sort()).toEqual([
      'bad_result',
      'provider_error',
    ]);
  });

  it('tu choi tam thoi: thu lai dung 3 lan roi failed', async () => {
    const worker = await buildWorker(provider);
    respondWith({ outcome: 'rejected', code: 'BUSY', retryable: true });
    await guestOrder(a);
    await makeDue();
    for (let i = 0; i < 8; i++) await worker.runOnce();
    expect(provider.sent).toHaveLength(1 + DEFAULT_ALERT_CONFIG.maxRetries);
    expect(await messages()).toEqual([
      expect.objectContaining({
        status: 'failed',
        errorCode: 'busy',
        attempts: 4,
      }),
    ]);
  });

  it('tu choi tam thoi roi duoc nhan: lan sau thanh cong', async () => {
    const worker = await buildWorker(provider);
    respondWith({ outcome: 'rejected', code: 'busy', retryable: true });
    await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    respondWith({
      outcome: 'accepted',
      providerMessageId: 'p-1',
      costVnd: 350,
    });
    await worker.runOnce();
    expect(provider.sent).toHaveLength(2);
    const { rows } = await pool.query(
      'SELECT status, attempts, provider_message_id, cost_vnd, error_code FROM alert_messages',
    );
    expect(rows).toEqual([
      {
        status: 'accepted',
        attempts: 2,
        provider_message_id: 'p-1',
        cost_vnd: '350',
        error_code: null,
      },
    ]);
  });

  it('giua hai lan thu ma don duoc nhan: skipped, khong goi lan hai', async () => {
    const worker = await buildWorker(provider);
    respondWith({ outcome: 'rejected', code: 'busy', retryable: true });
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    await acknowledge(a, bookingId);
    await worker.runOnce();
    expect(provider.sent).toHaveLength(1);
    expect(await messages()).toEqual([
      expect.objectContaining({ status: 'skipped', errorCode: 'acknowledged' }),
    ]);
  });

  it('tu choi vinh vien: failed ngay', async () => {
    const worker = await buildWorker(provider);
    respondWith({
      outcome: 'rejected',
      code: 'invalid_number',
      retryable: false,
    });
    await guestOrder(a);
    await makeDue();
    await worker.runOnce();
    await worker.runOnce();
    expect(provider.sent).toHaveLength(1);
    expect(await messages()).toEqual([
      expect.objectContaining({
        status: 'failed',
        errorCode: 'invalid_number',
      }),
    ]);
  });
});

describe('test 8: han muc ngay', () => {
  beforeEach(async () => {
    await pool.query(
      `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
         removed_at = now(), removed_by = $2 WHERE id = $1`,
      [a.contacts[1], a.staffId],
    );
  });

  it('hai worker tranh tin cuoi cung cua han muc: chi mot tin di', async () => {
    const one = await buildWorker(provider);
    const two = await buildWorker(provider);
    for (let round = 0; round < 5; round++) {
      await pool.query('DELETE FROM alert_messages');
      provider.sent.length = 0;
      await enable(a, 1);
      await Promise.all([guestOrder(a), guestOrder(a)]);
      await makeDue();
      await Promise.all([one.planDue(), two.planDue()]);
      await Promise.all([one.sendDue(), two.sendDue()]);
      expect(provider.sent).toHaveLength(1);
      expect(
        (await messages()).map((m) => `${m.status}:${m.errorCode}`).sort(),
      ).toEqual(['accepted:null', 'skipped:daily_limit']);
    }
  });

  it('tin unknown va dang gui cung tinh vao han muc; mac dinh lay tu cau hinh', async () => {
    const worker = await buildWorker(provider, { dailyLimit: 2 });
    await enable(a); // daily_limit NULL: theo cấu hình (2)
    provider.respond = () => new Promise<never>(() => {});
    await guestOrder(a);
    await makeDue();
    await worker.runOnce(); // unknown
    respondWith({ outcome: 'accepted' });
    await guestOrder(a);
    await makeDue();
    await worker.runOnce(); // accepted
    await guestOrder(a);
    await makeDue();
    const limitHit = vi.fn();
    worker.onDailyLimit(limitHit);
    await worker.runOnce(); // hết hạn mức
    // Báo cho quầy (sau khi commit) để biết tin nhắn dự phòng đang tắt.
    expect(limitHit.mock.calls).toEqual([[a.id]]);
    expect(provider.sent).toHaveLength(2);
    expect((await messages()).map((m) => m.status).sort()).toEqual([
      'accepted',
      'skipped',
      'unknown',
    ]);
  });
});

describe('loi co dinh khong chan ca worker', () => {
  /** Trigger chỉ sống trong một test: làm một đơn hay một tin luôn lỗi. */
  async function withFault<T>(
    table: string,
    condition: string,
    work: () => Promise<T>,
  ): Promise<T> {
    await pool.query(`
      CREATE FUNCTION test_fault() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF ${condition} THEN RAISE EXCEPTION 'loi gia'; END IF;
        RETURN NEW;
      END $$;
      CREATE TRIGGER test_fault BEFORE UPDATE ON ${table}
        FOR EACH ROW EXECUTE FUNCTION test_fault();`);
    try {
      return await work();
    } finally {
      await pool.query(`DROP TRIGGER test_fault ON ${table};
        DROP FUNCTION test_fault();`);
    }
  }

  it('mot don lap tin loi: don khac van lap va gui', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const broken = await guestOrder(a);
    const good = await guestOrder(a);
    await makeDue();
    const round = await withFault(
      'booking_acks',
      `NEW.booking_id = '${broken}' AND NEW.escalated_at IS NOT NULL`,
      () => worker.runOnce(),
    );
    expect(round).toMatchObject({ planned: 2, sent: 2 });
    expect(await statuses(good)).toEqual(['accepted', 'accepted']);
    expect(await messages(broken)).toEqual([]);
    // Hết lỗi thì vòng sau xét lại đơn đó.
    expect(await worker.runOnce()).toMatchObject({ planned: 2, sent: 2 });
  });

  it('lap tin loi day ca lo: don den sau van duoc lap o vong ke', async () => {
    const worker = await buildWorker(provider, { batchSize: 2 });
    await enable(a);
    const broken = [await guestOrder(a), await guestOrder(a)];
    const good = await guestOrder(a);
    await makeDue();
    await pool.query(
      `UPDATE booking_acks SET escalate_at = escalate_at + interval '1 second'
       WHERE booking_id = $1`,
      [good],
    );
    await withFault(
      'booking_acks',
      `NEW.booking_id IN ('${broken.join("','")}') AND NEW.escalated_at IS NOT NULL`,
      async () => {
        expect(await worker.planDue()).toBe(0);
        expect(await worker.planDue()).toBe(2);
      },
    );
    expect(await messages(good)).toHaveLength(2);
    // Hết lỗi thì hai đơn kia vẫn được lập.
    expect(await worker.planDue()).toBe(4);
  });

  it('don chi loi mot lan khong bi cac don loi co dinh bo lai', async () => {
    const worker = await buildWorker(provider, { batchSize: 2 });
    await enable(a);
    const broken = [await guestOrder(a), await guestOrder(a)];
    const once = await guestOrder(a);
    await makeDue();
    await pool.query(
      `UPDATE booking_acks SET escalate_at = escalate_at + interval '1 second'
       WHERE booking_id = $1`,
      [once],
    );
    const fault = (ids: string[], rounds: number) =>
      withFault(
        'booking_acks',
        `NEW.booking_id IN ('${ids.join("','")}') AND NEW.escalated_at IS NOT NULL`,
        async () => {
          for (let i = 0; i < rounds; i++) await worker.planDue();
        },
      );
    await fault([...broken, once], 2);
    await fault(broken, 2);
    expect(await messages(once)).toHaveLength(2);
  });

  it('mot tin chuan bi loi: tin khac van gui, tin loi lui gio roi failed', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await withFault(
      'alert_messages',
      `NEW.status = 'sending' AND NEW.contact_id = '${a.contacts[0]}'`,
      async () => {
        for (let i = 0; i < 8; i++) await worker.runOnce();
      },
    );
    expect(provider.sent.map((m) => m.to)).toEqual([PHONES[1]]);
    const { rows } = await pool.query(
      `SELECT contact_id, status, error_code, prepare_failures, attempts
       FROM alert_messages WHERE booking_id = $1`,
      [bookingId],
    );
    const broken = rows.find((r) => r.contact_id === a.contacts[0]);
    expect(broken).toMatchObject({
      status: 'failed',
      error_code: 'prepare_failed',
      prepare_failures: DEFAULT_ALERT_CONFIG.maxPrepareFailures,
      attempts: 0,
    });
  });

  it('lap tin loi ca buoc: van gui tin da lap', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.planDue();
    vi.spyOn(worker, 'planDue').mockRejectedValue(new Error('hong'));
    await expect(worker.runOnce()).rejects.toThrow('hong');
    expect(await statuses(bookingId)).toEqual(['accepted', 'accepted']);
  });
});

describe('gioi han va tat may', () => {
  it('gui song song toi da 4 tin', async () => {
    const worker = await buildWorker(provider, { batchSize: 50 });
    await enable(a, 1000);
    for (let i = 0; i < 10; i++) await guestOrder(a);
    await makeDue();
    let running = 0;
    let peak = 0;
    provider.respond = async () => {
      peak = Math.max(peak, ++running);
      await new Promise((resolve) => setTimeout(resolve, 30));
      running--;
      return { outcome: 'accepted' };
    };
    expect(await worker.runOnce()).toMatchObject({ planned: 20, sent: 20 });
    expect(peak).toBeGreaterThan(1);
    expect(peak).toBeLessThanOrEqual(DEFAULT_ALERT_CONFIG.sendConcurrency);
  });

  it('dang tat may chu thi khong gui, tin giu pending', async () => {
    const worker = await buildWorker(provider);
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.planDue();
    await worker.onModuleDestroy();
    expect(await worker.sendDue()).toBe(0);
    expect(await statuses(bookingId)).toEqual(['pending', 'pending']);
    expect(provider.sent).toEqual([]);
  });

  it('tat may sau khi da sang sending, truoc khi goi: ve pending nguyen ven', async () => {
    // maxRetries 0: nếu bị tính là một lần thử thì tin đã thành failed.
    const worker = await buildWorker(provider, { maxRetries: 0 });
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.planDue();
    const internals = worker as unknown as {
      prepare: (...args: unknown[]) => Promise<unknown>;
      stopping: AbortController;
    };
    const prepare = internals.prepare.bind(worker);
    vi.spyOn(internals, 'prepare').mockImplementation(async (...args) => {
      const job = await prepare(...args);
      internals.stopping.abort();
      return job;
    });
    expect(await worker.sendDue()).toBe(0);
    expect(provider.sent).toEqual([]);
    const { rows } = await pool.query<{
      status: string;
      attempts: number;
      due: boolean;
    }>(
      `SELECT status, attempts, available_at <= now() AS due
       FROM alert_messages WHERE booking_id = $1`,
      [bookingId],
    );
    expect(rows).toEqual([
      { status: 'pending', attempts: 0, due: true },
      { status: 'pending', attempts: 0, due: true },
    ]);
    // Tiến trình khác gửi tiếp ngay.
    const next = await buildWorker(provider, { maxRetries: 0 });
    expect(await next.sendDue()).toBe(2);
    expect(await statuses(bookingId)).toEqual(['accepted', 'accepted']);
  });

  it('tat may khi dang goi: van cho ket qua, khong thanh unknown', async () => {
    const worker = await buildWorker(provider, { sendTimeoutMs: 2_000 });
    await enable(a);
    const bookingId = await guestOrder(a);
    await makeDue();
    await worker.planDue();
    provider.respond = async (_message, signal) => {
      void worker.onModuleDestroy();
      await new Promise((resolve) => setTimeout(resolve, 50));
      expect(signal.aborted).toBe(false);
      return { outcome: 'accepted' };
    };
    await worker.sendDue();
    // Tin đầu đang gọi lúc tắt máy vẫn accepted; tin sau chưa bắt đầu thì còn pending.
    expect((await statuses(bookingId)).filter((s) => s === 'unknown')).toEqual(
      [],
    );
    expect(await statuses(bookingId)).toContain('accepted');
  });

  it('fake khong gui khi signal da huy', async () => {
    const result = await provider.send(
      {
        messageId: randomUUID(),
        to: PHONES[0],
        template: 'booking_waiting',
        params: {
          hotelCode: 'KSA',
          bookingCode: 'K7M2QX',
          waitingSince: '14:05',
        },
      },
      AbortSignal.abort(),
    );
    expect(result).toMatchObject({ outcome: 'rejected', retryable: true });
    expect(provider.sent).toEqual([]);
  });
});

describe('test 9: bat tinh nang khi dang co don cu', () => {
  it('khong gui cho don cu, gui cho don moi', async () => {
    const worker = await buildWorker(provider);
    const old = await guestOrder(a);
    await enable(a, null, '0 seconds');
    const fresh = await guestOrder(a);
    await makeDue();
    expect(await worker.runOnce()).toMatchObject({ planned: 2, sent: 2 });
    expect(await messages(old)).toEqual([]);
    expect(await statuses(fresh)).toEqual(['accepted', 'accepted']);
  });
});

describe('test 10: rieng tu', () => {
  it('bietdanh la, gui loi: tin, bang va log khong co biet danh hay so dien thoai', async () => {
    const logged: string[] = [];
    const capture = (...args: unknown[]) => {
      logged.push(args.map((x) => JSON.stringify(x) ?? String(x)).join(' '));
    };
    for (const method of [
      'log',
      'warn',
      'error',
      'debug',
      'verbose',
    ] as const) {
      vi.spyOn(Logger.prototype, method).mockImplementation(capture);
      vi.spyOn(Logger, method).mockImplementation(capture);
    }
    for (const method of ['log', 'warn', 'error', 'info'] as const) {
      vi.spyOn(console, method).mockImplementation(capture);
    }
    const worker = await buildWorker(provider);
    await enable(a);
    // Một số bị từ chối, một số nhà cung cấp ném lỗi có nhắc lại số và biệt danh.
    provider.respond = (message) =>
      message.to === PHONES[0]
        ? Promise.resolve({
            outcome: 'rejected',
            code: `bad ${message.to} ${NICKNAME}`,
            retryable: false,
          })
        : Promise.reject(new Error(`loi gui ${message.to} cho ${NICKNAME}`));
    const bookingId = await guestOrder(a);
    await makeDue('5 minutes');
    await worker.runOnce();
    expect(await statuses(bookingId)).toEqual(['failed', 'unknown']);
    expect(logged.length).toBeGreaterThan(0);

    const { rows } = await pool.query(
      `SELECT to_jsonb(m) AS row FROM alert_messages m
       UNION ALL SELECT to_jsonb(l) FROM audit_log l
       UNION ALL SELECT to_jsonb(k) FROM booking_acks k`,
    );
    const haystacks = [
      ...rows.map((r) => JSON.stringify(r)),
      ...logged,
      ...provider.sent.map((m) => JSON.stringify(m.params)),
      ...provider.sent.map((m) => renderBookingWaiting(m.params)),
    ];
    const nicknameParts = NICKNAME.toLowerCase().split(' ');
    for (const text of haystacks) {
      const lower = text.toLowerCase();
      for (const part of nicknameParts) expect(lower).not.toContain(part);
      for (const digits of DIGITS) expect(text).not.toContain(digits);
    }
  });
});
