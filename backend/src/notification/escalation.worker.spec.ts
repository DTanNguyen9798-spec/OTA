import { Logger } from '@nestjs/common';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { alertContactContext } from '../alert/alert-contact.service.js';
import type {
  AlertMessage,
  AlertProvider,
  SendResult,
} from '../alert/alert-provider.js';
import { USED_TODAY_SQL } from '../alert/alert-settings.js';
import { DEFAULT_ALERT_CONFIG, type AlertConfig } from '../alert/alert.config.js';
import type { FieldCrypto } from '../crypto/field-crypto.js';
import type { DatabaseService } from '../database/database.service.js';
import { EscalationWorker } from './escalation.worker.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
const CONTACT = '00000000-0000-4000-8000-0000000000c1';
const BOOKING = '00000000-0000-4000-8000-0000000000b1';
const MESSAGE = '101';
// Dữ liệu riêng tư: không được lọt vào log hay tin nhắn.
const PHONE = '0900000000';
const NICKNAME = 'Be Na';

interface Call {
  sql: string;
  params: unknown[];
  inTx: boolean;
}

interface Scenario {
  lost: { id: string }[];
  dueAcks: { bookingId: string }[];
  dueMessages: { id: string; bookingId: string }[];
  /** null: dòng bookings đang bị khoá (SKIP LOCKED bỏ qua). */
  lockedHotel: string | null;
  ackStillDue: boolean;
  state: Record<string, unknown>;
  contact: {
    hotelId: string;
    contactId: string;
    phoneEncrypted: string | null;
  } | null;
  settings: { enabled: boolean; limit: number; timezone: string } | null;
  used: number;
  attempts: number;
  inserted: number;
}

function scenario(over: Partial<Scenario> = {}): Scenario {
  return {
    lost: [],
    dueAcks: [],
    dueMessages: [],
    lockedHotel: HOTEL,
    ackStillDue: true,
    state: {
      bookingStatus: 'confirmed',
      ackStatus: 'waiting',
      beforeEnd: true,
      enabled: true,
      hotelCode: 'MAU',
      bookingCode: '7K4M2P',
      waitingSince: '14:05',
      // Cột thừa giả lập: worker không được đưa vào tin.
      nickname: NICKNAME,
    },
    contact: { hotelId: HOTEL, contactId: CONTACT, phoneEncrypted: 'enc' },
    settings: { enabled: true, limit: 20, timezone: 'Asia/Ho_Chi_Minh' },
    used: 0,
    attempts: 1,
    inserted: 1,
    ...over,
  };
}

function respond(s: Scenario, sql: string): { rows: object[]; rowCount: number } {
  const rows = (r: object[]) => ({ rows: r, rowCount: r.length });
  if (sql === USED_TODAY_SQL) return rows([{ used: s.used }]);
  if (sql.includes('AS "bookingStatus"')) return rows([s.state]);
  if (/sending_at < now\(\)/.test(sql)) return rows(s.lost);
  if (sql.includes('NULLS FIRST, escalate_at')) return rows(s.dueAcks);
  if (sql.includes('ORDER BY available_at, id')) return rows(s.dueMessages);
  if (sql.includes('FOR UPDATE SKIP LOCKED')) {
    return rows(s.lockedHotel ? [{ hotelId: s.lockedHotel }] : []);
  }
  if (/booking_id = \$1 AND status = 'waiting'/.test(sql)) {
    return rows(s.ackStillDue ? [{}] : []);
  }
  if (sql.includes('INSERT INTO alert_messages')) {
    return { rows: [], rowCount: s.inserted };
  }
  if (sql.includes('JOIN alert_contacts c')) {
    return rows(s.contact ? [s.contact] : []);
  }
  if (sql.includes('FROM hotel_alert_settings s JOIN hotels')) {
    return rows(s.settings ? [s.settings] : []);
  }
  if (sql.includes("SET status = 'sending'")) {
    return rows([{ attempts: s.attempts }]);
  }
  return rows([]);
}

function fakeDb(s: Scenario) {
  const calls: Call[] = [];
  const query = vi.fn(async (sql: string, params: unknown[] = []) => {
    calls.push({ sql, params, inTx: false });
    return respond(s, sql).rows;
  });
  const transaction = vi.fn(
    async (work: (tx: unknown) => Promise<unknown>) => {
      const tx = {
        query: vi.fn(async (sql: string, params: unknown[] = []) => {
          calls.push({ sql, params, inTx: true });
          return respond(s, sql);
        }),
      };
      return work(tx);
    },
  );
  const db = { query, transaction } as unknown as DatabaseService;
  const find = (pattern: RegExp | string) =>
    calls.filter((c) =>
      typeof pattern === 'string' ? c.sql.includes(pattern) : pattern.test(c.sql),
    );
  return { db, calls, query, transaction, find };
}

function setup(
  over: Partial<Scenario> = {},
  opts: {
    send?: (m: AlertMessage, signal: AbortSignal) => Promise<SendResult>;
    noProvider?: boolean;
    config?: Partial<AlertConfig>;
    decrypt?: (cipher: string, context: string) => string;
  } = {},
) {
  const s = scenario(over);
  const fake = fakeDb(s);
  const send = vi.fn<
    (m: AlertMessage, signal: AbortSignal) => Promise<SendResult>
  >(
    opts.send ??
      (async (): Promise<SendResult> => ({
        outcome: 'accepted',
        providerMessageId: 'pm-1',
        costVnd: 500,
      })),
  );
  const provider: AlertProvider = { name: 'fake', deduplicates: false, send };
  const decrypt = vi.fn<(cipher: string, context: string) => string>(
    opts.decrypt ?? (() => PHONE),
  );
  const config: AlertConfig = {
    ...DEFAULT_ALERT_CONFIG,
    provider: 'fake',
    ...opts.config,
  };
  const worker = new EscalationWorker(
    fake.db,
    { decrypt } as unknown as FieldCrypto,
    config,
    opts.noProvider ? null : provider,
  );
  return { worker, send, decrypt, config, s, ...fake };
}

let logs: string[];

beforeEach(() => {
  logs = [];
  for (const level of ['log', 'warn', 'error'] as const) {
    vi.spyOn(Logger.prototype, level).mockImplementation((message: unknown) => {
      logs.push(String(message));
    });
  }
});

afterEach(() => {
  vi.restoreAllMocks();
});

function expectPrivateLogs() {
  for (const line of logs) {
    expect(line).not.toContain(PHONE);
    expect(line).not.toContain(NICKNAME);
  }
}

describe('EscalationWorker: khong co nha cung cap (ALERT_PROVIDER=none)', () => {
  it('start khong chay vong, runOnce bao loi ma khong cham database', async () => {
    const { worker, query, transaction } = setup({}, { noProvider: true });
    worker.start();
    await expect(worker.runOnce()).rejects.toThrow('Chua cau hinh ALERT_PROVIDER');
    expect(query).not.toHaveBeenCalled();
    expect(transaction).not.toHaveBeenCalled();
    await worker.onModuleDestroy();
  });
});

describe('EscalationWorker.start', () => {
  it('goi hai lan thi bao loi; tat may chu thi vong dung', async () => {
    const { worker } = setup();
    worker.start();
    expect(() => worker.start()).toThrow('EscalationWorker da chay');
    await worker.onModuleDestroy();
  });
});

describe('EscalationWorker.markLost', () => {
  it('tin sending qua han thanh unknown, khong gui lai, log chi co ID', async () => {
    const { worker, find, send } = setup({ lost: [{ id: '7' }, { id: '8' }] });
    expect(await worker.markLost()).toBe(2);
    const [update] = find(/sending_at < now\(\)/);
    expect(update.sql).toContain("SET status = 'unknown'");
    expect(update.params).toEqual([DEFAULT_ALERT_CONFIG.lostAfterSeconds]);
    expect(send).not.toHaveBeenCalled();
    expect(logs.filter((l) => l.includes('unknown'))).toHaveLength(2);
  });
});

describe('EscalationWorker.planDue (buoc A, sau 60 giay chua nhan)', () => {
  it('don toi han, con cho, tinh nang bat: lap tin cho moi so dang dung roi danh dau da xet', async () => {
    const { worker, find } = setup({
      dueAcks: [{ bookingId: BOOKING }],
      inserted: 2,
    });
    expect(await worker.planDue()).toBe(2);
    const [insert] = find('INSERT INTO alert_messages');
    expect(insert.inTx).toBe(true);
    expect(insert.params).toEqual([BOOKING, HOTEL]);
    expect(insert.sql).toContain('ON CONFLICT (booking_id, contact_id) DO NOTHING');
    expect(find('SET escalated_at')).toHaveLength(1);
  });

  it('chi xet don waiting, chua escalate, escalate_at <= now() theo dong ho PostgreSQL', async () => {
    const { worker, find } = setup();
    await worker.planDue();
    const [select] = find('NULLS FIRST, escalate_at');
    expect(select.sql).toContain("status = 'waiting'");
    expect(select.sql).toContain('escalated_at IS NULL');
    expect(select.sql).toContain('escalate_at <= now()');
    expect(select.params).toEqual([DEFAULT_ALERT_CONFIG.batchSize, []]);
  });

  it.each([
    ['acknowledged', { ackStatus: 'acknowledged' }],
    ['closed', { ackStatus: 'cancelled' }],
    ['booking_inactive', { bookingStatus: 'cancelled' }],
    ['stay_ended', { beforeEnd: false }],
    ['disabled', { enabled: false }],
  ])('%s: khong lap tin nhung van danh dau da xet', async (_reason, patch) => {
    const base = scenario().state;
    const { worker, find } = setup({
      dueAcks: [{ bookingId: BOOKING }],
      state: { ...base, ...patch },
    });
    expect(await worker.planDue()).toBe(0);
    expect(find('INSERT INTO alert_messages')).toHaveLength(0);
    expect(find('SET escalated_at')).toHaveLength(1);
  });

  it('dong bookings dang bi khoa: bo qua, khong danh dau, vong sau xet lai', async () => {
    const { worker, find } = setup({
      dueAcks: [{ bookingId: BOOKING }],
      lockedHotel: null,
    });
    expect(await worker.planDue()).toBe(0);
    expect(find('INSERT INTO alert_messages')).toHaveLength(0);
    expect(find('SET escalated_at')).toHaveLength(0);
  });

  it('don vua duoc nhan sau khi khoa (ack khong con waiting): khong lap, khong danh dau', async () => {
    const { worker, find } = setup({
      dueAcks: [{ bookingId: BOOKING }],
      ackStillDue: false,
    });
    expect(await worker.planDue()).toBe(0);
    expect(find('INSERT INTO alert_messages')).toHaveLength(0);
    expect(find('SET escalated_at')).toHaveLength(0);
  });

  it('mot don loi khong chan don khac; log khong chua noi dung loi', async () => {
    const other = '00000000-0000-4000-8000-0000000000b2';
    const { worker, transaction } = setup({
      dueAcks: [{ bookingId: BOOKING }, { bookingId: other }],
    });
    const real = transaction.getMockImplementation()!;
    transaction.mockImplementationOnce(async () => {
      throw new Error(`loi co so ${PHONE} va ten ${NICKNAME}`);
    });
    transaction.mockImplementation(real);
    expect(await worker.planDue()).toBe(1);
    expect(transaction).toHaveBeenCalledTimes(2);
    expect(logs.some((l) => l.includes(BOOKING))).toBe(true);
    expectPrivateLogs();
  });

  it('khong goi nha cung cap trong buoc lap tin', async () => {
    const { worker, send } = setup({ dueAcks: [{ bookingId: BOOKING }] });
    await worker.planDue();
    expect(send).not.toHaveBeenCalled();
  });
});

describe('EscalationWorker.sendDue (buoc B, gui)', () => {
  const due = { dueMessages: [{ id: MESSAGE, bookingId: BOOKING }] };

  it('gui dung so da giai ma, chi ba gia tri trong tin, ghi accepted', async () => {
    const { worker, send, decrypt, find } = setup(due);
    expect(await worker.sendDue()).toBe(1);
    expect(decrypt).toHaveBeenCalledWith('enc', alertContactContext(HOTEL, CONTACT));
    expect(send).toHaveBeenCalledTimes(1);
    const [message] = send.mock.calls[0];
    expect(message).toEqual({
      messageId: MESSAGE,
      to: PHONE,
      template: 'booking_waiting',
      params: { hotelCode: 'MAU', bookingCode: '7K4M2P', waitingSince: '14:05' },
    });
    expect(JSON.stringify(message.params)).not.toContain(NICKNAME);
    const [claim] = find("SET status = 'sending'");
    expect(claim.inTx).toBe(true);
    const [accepted] = find("SET status = 'accepted'");
    expect(accepted.inTx).toBe(false);
    expect(accepted.params).toEqual([MESSAGE, 1, 'pm-1', 500]);
    expectPrivateLogs();
  });

  it('chi lay tin pending da toi gio', async () => {
    const { worker, find } = setup();
    await worker.sendDue();
    const [select] = find('ORDER BY available_at, id');
    expect(select.sql).toContain("status = 'pending'");
    expect(select.sql).toContain('available_at <= now()');
  });

  it('tin da bi worker khac lay (khong con pending): khong gui', async () => {
    const { worker, send, find } = setup({ ...due, contact: null });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(find("SET status = 'skipped'")).toHaveLength(0);
  });

  it.each([
    ['acknowledged', { ackStatus: 'acknowledged' }],
    ['booking_inactive', { bookingStatus: 'cancelled' }],
    ['stay_ended', { beforeEnd: false }],
    ['hotel_code_missing', { hotelCode: null }],
  ])('kiem tra lai truoc khi gui, %s: skipped, khong gui', async (reason, patch) => {
    const base = scenario().state;
    const { worker, send, find } = setup({ ...due, state: { ...base, ...patch } });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    const [skip] = find("SET status = 'skipped'");
    expect(skip.params).toEqual([MESSAGE, reason]);
  });

  it('so nhan tin da bi xoa: skipped contact_removed', async () => {
    const { worker, send, find } = setup({
      ...due,
      contact: { hotelId: HOTEL, contactId: CONTACT, phoneEncrypted: null },
    });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(find("SET status = 'skipped'")[0].params).toEqual([
      MESSAGE,
      'contact_removed',
    ]);
  });

  it('quay vua tat tinh nang (dong cau hinh da khoa): skipped disabled', async () => {
    const { worker, send, find } = setup({
      ...due,
      settings: { enabled: false, limit: 20, timezone: 'Asia/Ho_Chi_Minh' },
    });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(find("SET status = 'skipped'")[0].params).toEqual([MESSAGE, 'disabled']);
  });

  it('het han muc trong ngay: skipped daily_limit, bao cho quay sau commit', async () => {
    const { worker, send, find } = setup({
      ...due,
      used: 20,
      settings: { enabled: true, limit: 20, timezone: 'Asia/Ho_Chi_Minh' },
    });
    const listener = vi.fn();
    worker.onDailyLimit(listener);
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(find("SET status = 'skipped'")[0].params).toEqual([
      MESSAGE,
      'daily_limit',
    ]);
    expect(listener).toHaveBeenCalledTimes(1);
    expect(listener).toHaveBeenCalledWith(HOTEL);
    // Đếm bằng câu lệnh riêng sau khi khoá dòng cấu hình, theo múi giờ khách sạn.
    const [count] = find(USED_TODAY_SQL);
    expect(count.params).toEqual([HOTEL, 'Asia/Ho_Chi_Minh']);
  });

  it('listener het han muc nem loi: khong lam hong vong gui', async () => {
    const { worker, send, find } = setup({ ...due, used: 20 });
    const listener = vi.fn<(hotelId: string) => void>(() => {
      throw new Error(PHONE);
    });
    worker.onDailyLimit(listener);
    await expect(worker.sendDue()).resolves.toBe(0);
    // Listener đã chạy đúng một lần với đúng khách sạn, rồi lỗi của nó bị nuốt.
    expect(listener).toHaveBeenCalledTimes(1);
    expect(listener).toHaveBeenCalledWith(HOTEL);
    expect(send).not.toHaveBeenCalled();
    expect(find("SET status = 'skipped'")[0].params).toEqual([
      MESSAGE,
      'daily_limit',
    ]);
    expectPrivateLogs();
  });

  it('tat may chu giua luc chuan bi va luc goi: tra ve pending, khong gui, khong tinh lan thu', async () => {
    const { worker, send, decrypt, find, transaction } = setup(due);
    const prepare = transaction.getMockImplementation()!;
    transaction.mockImplementation(async (work) => {
      const job = await prepare(work);
      // Tắt máy chủ sau khi tin đã sang `sending`, trước khi gọi nhà cung cấp.
      await worker.onModuleDestroy();
      return job;
    });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(decrypt).not.toHaveBeenCalled();
    const [rollback] = find("SET status = 'pending', attempts = attempts - 1");
    expect(rollback.inTx).toBe(false);
    expect(rollback.params).toEqual([MESSAGE, 1]);
    // Không ghi kết quả cuối (accepted/unknown/skipped...) cho tin này.
    expect(find("SET status = 'skipped'")).toHaveLength(0);
    expect(find('finished_at = clock_timestamp() WHERE')).toHaveLength(0);
    expectPrivateLogs();
  });

  it('nha cung cap nem loi: unknown provider_error, khong gui lai', async () => {
    const { worker, send, find } = setup(due, {
      send: async () => {
        throw new Error(`gui toi ${PHONE} loi`);
      },
    });
    expect(await worker.sendDue()).toBe(1);
    expect(send).toHaveBeenCalledTimes(1);
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, 1, 'unknown', 'provider_error']);
    expect(find("SET status = 'pending'")).toHaveLength(0);
    expectPrivateLogs();
  });

  it('nha cung cap khong tra loi trong han: unknown timeout', async () => {
    const { worker, find } = setup(due, {
      config: { sendTimeoutMs: 20 },
      send: () => new Promise<SendResult>(() => {}),
    });
    expect(await worker.sendDue()).toBe(1);
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, 1, 'unknown', 'timeout']);
  });

  it('ket qua la tu nha cung cap: unknown bad_result', async () => {
    const { worker, find } = setup(due, {
      send: async () => ({ outcome: 'ok' }) as unknown as SendResult,
    });
    await worker.sendDue();
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, 1, 'unknown', 'bad_result']);
  });

  it('accepted voi costVnd sai dang: ghi null, cat providerMessageId 200 ky tu', async () => {
    const { worker, find } = setup(due, {
      send: async () => ({
        outcome: 'accepted',
        providerMessageId: 'x'.repeat(300),
        costVnd: -1,
      }),
    });
    await worker.sendDue();
    const [accepted] = find("SET status = 'accepted'");
    expect(accepted.params).toEqual([MESSAGE, 1, 'x'.repeat(200), null]);
  });

  it.each([
    ['0901234567', '[sdt]'],
    ['sms-84901234567-17', 'sms-[sdt]-17'],
    ['+84 901 234 567', '[sdt]'],
    ['to_0901-234-567', 'to_[sdt]'],
    ['+84901234567-17', '[sdt]-17'],
    ['sms:0901:234:567', 'sms:[sdt]'],
    ['sms/0901/234/567/9', 'sms/[sdt]/9'],
    ['0084901234567', '[sdt]'],
    ['0084 901.234.567', '[sdt]'],
    ['0901234567-84912345678', '[sdt]-[sdt]'],
    // Dau ngan khac: phay, gach dung, cong, gach ngang dai.
    ['0901,234,567', '[sdt]'],
    ['0901|234|567', '[sdt]'],
    ['sms+0901+234+567', 'sms+[sdt]'],
    ['0901–234—567', '[sdt]'],
    ['028‒3822―1234', '[sdt]'],
    ['0901‐234‑567', '[sdt]'],
    ['0901−234−567', '[sdt]'],
    ['+84|901,234–567', '[sdt]'],
    ['0901234567,0912345678', '[sdt],[sdt]'],
    // Di dong co ngoac quanh dau so.
    ['(090) 123 4567', '([sdt]'],
    ['sms-(090) 123 4567-17', 'sms-([sdt]-17'],
    // Day so truoc dau phay khong duoc ghep vao so.
    ['08:05:10,0901-234-567', '08:05:10,[sdt]'],
    // May ban: 02x + 8 so, hoac +84/84/0084 roi 2x + 8 so.
    ['02838221234', '[sdt]'],
    ['sms-02438221234-17', 'sms-[sdt]-17'],
    ['(028) 3822 1234', '([sdt]'],
    ['028 - 3822.1234', '[sdt]'],
    ['028-3822-123-4', '[sdt]'],
    ['+842838221234', '[sdt]'],
    ['+84 (28) 3822 1234', '[sdt]'],
    ['842838221234/9', '[sdt]/9'],
    ['00842838221234', '[sdt]'],
    ['0084 28 3822 1234', '[sdt]'],
    ['+84 (0)28 3822 1234', '[sdt]'],
    ['+84 (0) 901 234 567', '[sdt]'],
    ['02838221234-0901234567', '[sdt]-[sdt]'],
    // Dau 02 nhung chi 10 so: van che, giu hau to.
    ['0283822123-17', '[sdt]-17'],
    [`${'x'.repeat(194)}:02838221234`, `${'x'.repeat(194)}:[sdt]`],
    // So vat qua vi tri 200: khong lot phan dau.
    [`${'x'.repeat(194)}:0901234567`, `${'x'.repeat(194)}:[sdt]`],
    [`${'x'.repeat(196)}:0901234567`, `${'x'.repeat(196)}:[sd`],
    // Qua dai: cat tho truoc khi che.
    [`0901234567${'-'.repeat(5000)}`, `[sdt]${'-'.repeat(195)}`],
    // Ma vung di dong trong ngoac, so 0 thua sau +84.
    ['(090) 123 4567', '([sdt]'],
    ['+84 (0)901234567', '[sdt]'],
    ['+84 (0)90-123-4567', '[sdt]'],
    // Dau 06.
    ['0692345678', '[sdt]'],
    // So dung sau ngay (va gio): giu ngay, che tron so.
    ['20261223-0901234567', '20261223-[sdt]'],
    ['20261223-02838221234', '20261223-[sdt]'],
    ['2026-08-24 090 123 4567', '2026-08-24 [sdt]'],
    // Hai dau ngan khac nhau thi khong phai ngay.
    ['2026-0901-234-567', '2026-[sdt]'],
    ['2026.0912.345.678', '2026.[sdt]'],
    ['2026-08-24 08:45:10 0901234567', '2026-08-24 08:45:10 [sdt]'],
    ['2026-08-24 09:01:23:4567', '2026-08-24 [sdt]'],
    // Khong phan biet duoc gio + so thu tu voi so dien thoai: van che.
    ['20261223-084510-1234', '20261223-[sdt]'],
    // Ma 10 so bat dau 0 nhung khong phai dau so Viet Nam: khong doi.
    ['0123456789', '0123456789'],
    ['sms-0012345678-17', 'sms-0012345678-17'],
    ['0412-345-678', '0412-345-678'],
    ['84123456789', '84123456789'],
    // Ngay gio trong ma tin: khong doi.
    ['20261223-084510-17', '20261223-084510-17'],
    ['2026-08-24 08:45:10', '2026-08-24 08:45:10'],
    ['2026/08/24-12345', '2026/08/24-12345'],
    ['2026-08-24T08:45:10-1234', '2026-08-24T08:45:10-1234'],
    ['20261223 08:45:10.1234', '20261223 08:45:10.1234'],
    // Ma tin that: khong doi.
    ['1234567890', '1234567890'],
    ['12345678901', '12345678901'],
    ['22838221234', '22838221234'],
    ['028382212345', '028382212345'],
    ['+12025550123', '+12025550123'],
    ['7201234567890123456', '7201234567890123456'],
    // Tien to ngay + gach: khong doi.
    ['20261223-000123', '20261223-000123'],
    ['20261223-1234567890', '20261223-1234567890'],
    ['20261223-a1b2c3d4', '20261223-a1b2c3d4'],
    [
      '3f2b8c1e-9d47-4a60-8e15-b7c2d9f0a613',
      '3f2b8c1e-9d47-4a60-8e15-b7c2d9f0a613',
    ],
  ])('che so dien thoai trong providerMessageId: %s', async (id, saved) => {
    const { worker, find } = setup(due, {
      send: async () => ({ outcome: 'accepted', providerMessageId: id }),
    });
    await worker.sendDue();
    const [accepted] = find("SET status = 'accepted'");
    expect(accepted.params).toEqual([MESSAGE, 1, saved, null]);
  });

  it('tu choi tam thoi, con luot: ve pending, lui gio thu lai', async () => {
    const { worker, find, config } = setup(
      { ...due, attempts: 1 },
      {
        send: async () => ({ outcome: 'rejected', code: 'Busy', retryable: true }),
      },
    );
    await worker.sendDue();
    const [retry] = find("SET status = 'pending', error_code");
    expect(retry.params).toEqual([MESSAGE, 1, 'busy', config.retryDelaySeconds]);
  });

  it('tu choi tam thoi nhung het luot: failed', async () => {
    const { worker, find, config } = setup(
      { ...due, attempts: DEFAULT_ALERT_CONFIG.maxRetries + 1 },
      {
        send: async () => ({ outcome: 'rejected', code: 'busy', retryable: true }),
      },
    );
    await worker.sendDue();
    expect(find("SET status = 'pending', error_code")).toHaveLength(0);
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, config.maxRetries + 1, 'failed', 'busy']);
  });

  it.each([
    ['co so dien thoai', `invalid_to_${PHONE}`],
    ['so co dau gach', 'to_0901-234-567'],
    ['so co dau cham va hai cham', 'e:0901.234:567'],
    ['ky tu la', 'loi: so khong hop le'],
    ['qua dai', 'a'.repeat(41)],
  ])('ma loi nha cung cap %s: ghi unrecognized, khong lot vao log', async (_t, code) => {
    const { worker, find } = setup(due, {
      send: async () => ({ outcome: 'rejected', code, retryable: false }),
    });
    await worker.sendDue();
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, 1, 'failed', 'unrecognized']);
    expectPrivateLogs();
    for (const line of logs) expect(line).not.toContain(code);
  });

  it('giai ma so loi: failed decrypt_failed, khong goi nha cung cap', async () => {
    const { worker, send, find } = setup(due, {
      decrypt: () => {
        throw new Error('bad key');
      },
    });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    const [done] = find('finished_at = clock_timestamp() WHERE');
    expect(done.params).toEqual([MESSAGE, 1, 'failed', 'decrypt_failed']);
  });

  it('buoc chuan bi loi: tang prepare_failures, lui gio, log khong chua noi dung loi', async () => {
    const { worker, send, transaction, find, config } = setup(due);
    transaction.mockImplementationOnce(async () => {
      throw new Error(`loi ${PHONE}`);
    });
    expect(await worker.sendDue()).toBe(0);
    expect(send).not.toHaveBeenCalled();
    const [failed] = find('prepare_failures = prepare_failures + 1');
    expect(failed.params).toEqual([
      MESSAGE,
      config.maxPrepareFailures,
      config.retryDelaySeconds,
    ]);
    expectPrivateLogs();
  });

  it('dang tat may chu: khong lay tin moi', async () => {
    const { worker, send, transaction } = setup(due);
    await worker.onModuleDestroy();
    expect(await worker.sendDue()).toBe(0);
    expect(transaction).not.toHaveBeenCalled();
    expect(send).not.toHaveBeenCalled();
  });

  it('ghi ket qua chi khop dung lan thu (status sending va attempts)', async () => {
    const { worker, find } = setup({ ...due, attempts: 3 });
    await worker.sendDue();
    const [accepted] = find("SET status = 'accepted'");
    expect(accepted.sql).toContain("WHERE id = $1 AND status = 'sending' AND attempts = $2");
    expect(accepted.params.slice(0, 2)).toEqual([MESSAGE, 3]);
  });
});

describe('EscalationWorker.runOnce', () => {
  it('mot buoc loi thi cac buoc sau van chay, roi moi nem loi', async () => {
    const { worker, query, send } = setup({
      dueMessages: [{ id: MESSAGE, bookingId: BOOKING }],
    });
    const real = query.getMockImplementation()!;
    query.mockImplementationOnce(async () => {
      throw new Error('db down');
    });
    query.mockImplementation(real);
    await expect(worker.runOnce()).rejects.toThrow('db down');
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('tra so tin mat, so tin lap, so lan gui', async () => {
    const { worker } = setup({
      lost: [{ id: '9' }],
      dueAcks: [{ bookingId: BOOKING }],
      inserted: 1,
      dueMessages: [{ id: MESSAGE, bookingId: BOOKING }],
    });
    expect(await worker.runOnce()).toEqual({ lost: 1, planned: 1, sent: 1 });
  });
});

describe('EscalationWorker: con don ton thi khong nghi', () => {
  const config = { batchSize: 1, pollMs: 60_000 };
  const due = { dueMessages: [{ id: MESSAGE, bookingId: BOOKING }] };
  const settle = () => new Promise((resolve) => setTimeout(resolve, 20));

  it('lo gui day: lam tiep ngay toi khi het, roi moi nghi', async () => {
    let calls = 0;
    const ctx = setup(due, {
      config,
      send: async () => {
        if (++calls === 3) ctx.s.dueMessages = [];
        return { outcome: 'accepted' };
      },
    });
    ctx.worker.start();
    await settle();
    expect(ctx.send).toHaveBeenCalledTimes(3);
    // Ba vòng có tin, thêm một vòng thấy hết rồi mới nghỉ.
    expect(ctx.find('ORDER BY available_at, id')).toHaveLength(4);
    await ctx.worker.onModuleDestroy();
  });

  it('don trong lo dang bi khoa: nghi, khong quay vong rong', async () => {
    const { worker, find } = setup(
      { dueAcks: [{ bookingId: BOOKING }], lockedHotel: null },
      { config },
    );
    worker.start();
    await settle();
    expect(find('NULLS FIRST, escalate_at')).toHaveLength(1);
    await worker.onModuleDestroy();
  });

  it('chuan bi tin loi: nghi, khong quay vong rong', async () => {
    const { worker, find, transaction } = setup(due, { config });
    transaction.mockImplementation(async () => {
      throw new Error('mat ket noi');
    });
    worker.start();
    await settle();
    expect(find('ORDER BY available_at, id')).toHaveLength(1);
    await worker.onModuleDestroy();
  });
});
