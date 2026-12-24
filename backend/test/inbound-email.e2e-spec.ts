import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { DatabaseService } from '../src/database/database.service.js';
import {
  INTAKE_ACCOUNT,
  INTAKE_MISCONFIGURED,
} from '../src/intake/intake.config.js';
import { IntakeService } from '../src/intake/intake.service.js';
import type {
  MailboxCursor,
  MailboxReader,
} from '../src/intake/mailbox-reader.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const MAILBOX = 'he.thong@gmail.com';
const RECEIVED = new Date('2026-12-23T01:00:00Z');

interface Email {
  id: string;
  sender: string | null;
  messageId: string;
  status: string;
  reason: string;
  handledAt: string | null;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let intake: IntakeService;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });

const mail = (to: string, id: string) =>
  [
    `Delivered-To: ${to}`,
    `Message-ID: ${id}`,
    'From: Kenh <kenh@example.com>',
    '',
    '',
  ].join('\r\n');

/** Hộp thư giả: `mails[i]` có UID i + 1. */
class FakeMailbox implements MailboxReader {
  uidValidity = 1;
  mails: string[] = [];
  cursors: MailboxCursor[] = [];
  beforeReturn?: () => Promise<unknown>;

  async read(cursor: MailboxCursor, limit: number) {
    this.cursors.push(cursor);
    const after = cursor.uidValidity === this.uidValidity ? cursor.lastUid : 0;
    const messages = this.mails
      .map((text, i) => ({
        uid: i + 1,
        receivedAt: RECEIVED,
        headers: Buffer.from(text),
      }))
      .filter((m) => m.uid > after)
      .slice(0, limit);
    await this.beforeReturn?.();
    return {
      uidValidity: this.uidValidity,
      lastUid: messages.at(-1)?.uid ?? after,
      messages,
    };
  }
}

const due = () =>
  pool.query(
    "UPDATE inbound_mailboxes SET next_poll_at = now() - interval '1s'",
  );
const poll = async (mailbox: FakeMailbox) => {
  await due();
  return intake.poll(MAILBOX, mailbox);
};
const list = async (who: string, url = '/inbound-emails', status?: string) =>
  (
    await http()
      .get(url)
      .query(status ? { status } : {})
      .set(auth(who))
      .expect(200)
  ).body as Email[];
const PLATFORM = '/platform/inbound-emails';

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  delete process.env.INTAKE_IMAP_USER;
  delete process.env.INTAKE_IMAP_PASSWORD;
  const hasher = new PasswordHasher({ logN: 10 });
  const hash = await hasher.hash(PASSWORD);
  const hotel = async (code: string) =>
    (
      await pool.query<{ id: string }>(
        'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
        [code],
      )
    ).rows[0].id;
  hotelA = await hotel('KSA');
  hotelB = await hotel('KSB');
  const staff = (hotelId: string, code: string, role: string) =>
    pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, hash],
    );
  await staff(hotelA, 'CHUA', 'owner');
  await staff(hotelA, 'LETAN', 'receptionist');
  await staff(hotelA, 'QUANLY', 'manager');
  await staff(hotelA, 'KETOAN', 'accountant');
  await staff(hotelB, 'CHUB', 'owner');

  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      // AppModule không có vòng đọc thư: chỉ để API biết hộp nào đang dùng.
      .overrideProvider(INTAKE_ACCOUNT)
      .useValue({ user: MAILBOX, password: 'khong-dung' })
      // Cờ cấu hình dở không được phụ thuộc env máy chạy; ca đọc từ env nằm ở dưới.
      .overrideProvider(INTAKE_MISCONFIGURED)
      .useValue(false)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  intake = new IntakeService(app.get(DatabaseService));

  for (const [hotelCode, staffCode] of [
    ['KSA', 'CHUA'],
    ['KSA', 'LETAN'],
    ['KSA', 'QUANLY'],
    ['KSA', 'KETOAN'],
    ['KSB', 'CHUB'],
  ]) {
    const login = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode, password: PASSWORD })
      .expect(200);
    tokens[staffCode] = (login.body as { token: string }).token;
  }
  tokens.QTHT = (
    await app
      .get(PlatformAdminService)
      .grant({ code: 'QTHT', displayName: 'Quản trị' })
  ).token;
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(
    'TRUNCATE inbound_email_raw, inbound_emails, inbound_mailboxes',
  );
});

describe('thư gốc', () => {
  const DAY = 24 * 60 * 60_000;
  const content = Buffer.from([0x00, 0xff, 0x41]);
  /** Đọc các thư [mã khách sạn, mã thư, tuổi theo ngày]. */
  const read = async (...mails: [string, string, number][]) => {
    await due();
    return intake.poll(MAILBOX, {
      read: () =>
        Promise.resolve({
          uidValidity: 1,
          lastUid: mails.length,
          messages: mails.map(([code, id, days], i) => ({
            uid: i + 1,
            receivedAt: new Date(Date.now() - days * DAY),
            headers: Buffer.from(mail(`he.thong+${code}@gmail.com`, id)),
            raw: content,
          })),
        }),
    });
  };
  const kept = async () =>
    (
      await pool.query<{ id: string; content: Buffer; days: number }>(
        `SELECT e.message_id AS id, r.content,
                round(extract(epoch FROM r.raw_expires_at - e.received_at) / 86400)::int AS days
         FROM inbound_email_raw r JOIN inbound_emails e ON e.id = r.email_id
         ORDER BY e.message_id`,
      )
    ).rows;

  it('lưu nguyên byte, hạn 30 ngày từ lúc thư về; không lưu thư quá hạn, không rõ khách sạn, trùng', async () => {
    expect(
      await read(
        ['KSA', '<a@x>', 1],
        ['KSA', '<cu@x>', 31],
        ['KHONGCO', '<la@x>', 1],
        ['KSA', '<a@x>', 1],
      ),
    ).toEqual({ saved: 3 });
    expect(await kept()).toEqual([{ id: '<a@x>', content, days: 30 }]);
  });

  it('chỉ xoá thư gốc quá hạn, giữ dòng trong hàng chờ', async () => {
    await read(['KSA', '<a@x>', 1], ['KSA', '<b@x>', 1]);
    expect(await intake.purgeExpiredRaw()).toBe(0);
    await pool.query(
      `UPDATE inbound_email_raw SET raw_expires_at = now() - interval '1s'
       WHERE email_id = (SELECT id FROM inbound_emails WHERE message_id = '<a@x>')`,
    );
    expect(await intake.purgeExpiredRaw()).toBe(1);
    expect((await kept()).map((r) => r.id)).toEqual(['<b@x>']);
    expect((await list('CHUA')).length).toBe(2);
  });

  it('database chặn hạn dài hơn 30 ngày', async () => {
    await read(['KSA', '<a@x>', 1]);
    await expect(
      pool.query(
        `UPDATE inbound_email_raw SET raw_expires_at = now() + interval '31 days'`,
      ),
    ).rejects.toMatchObject({ constraint: 'inbound_email_raw_max_age' });
  });
});

describe('Chủ đọc thư gốc', () => {
  const CONTENT = 'Subject: Đơn mới\r\n\r\n<b>Khách Giả</b> 0900000000';
  const raw = (who: string, id: string) =>
    http().get(`/inbound-emails/${id}/raw`).set(auth(who));
  /** Một thư kèm thư gốc; `hotelId` null = thư không rõ khách sạn. */
  const seed = async (
    hotelId: string | null,
    content = Buffer.from(CONTENT),
  ) => {
    const { rows } = await pool.query<{ id: string }>(
      `WITH e AS (
         INSERT INTO inbound_emails
           (hotel_id, message_id, uid_validity, uid, received_at, reason)
         VALUES ($1::uuid, '<goc@x>', 1, 1, now(),
           CASE WHEN $1::uuid IS NULL THEN 'no_hotel_code' ELSE 'not_parsed' END)
         RETURNING id
       )
       INSERT INTO inbound_email_raw (email_id, content, raw_expires_at)
       SELECT id, $2, now() + interval '1 day' FROM e RETURNING email_id AS id`,
      [hotelId, content],
    );
    return rows[0].id;
  };
  const anonymous = (value: boolean) =>
    pool.query('UPDATE hotels SET guest_anonymous = $1', [value]);
  const views = async (id: string) =>
    (
      await pool.query(
        `SELECT s.code, a.hotel_id AS hotel, a.target_type AS type, a.details
         FROM audit_log a JOIN staff s ON s.id = a.actor_id
         WHERE a.action = 'inbound_email.raw_viewed' AND a.target_id = $1`,
        [id],
      )
    ).rows;

  beforeEach(() => anonymous(false));
  afterAll(() => anonymous(true));

  it('trả chữ thô, không cho lưu đệm; mỗi lần xem một dòng nhật ký không có nội dung', async () => {
    const id = await seed(hotelA);
    for (let i = 0; i < 2; i++) {
      const { body } = await raw('CHUA', id)
        .expect(200)
        .expect('Content-Type', /json/)
        .expect('Cache-Control', 'no-store');
      expect(body).toEqual({
        id,
        content: CONTENT.replaceAll('\r\n', '\n'),
        truncated: false,
        expiresAt: expect.any(String),
      });
    }
    const line = {
      code: 'CHUA',
      hotel: hotelA,
      type: 'inbound_email',
      details: {},
    };
    expect(await views(id)).toEqual([line, line]);
  });

  it('thư MIME: giải mã tiêu đề và nội dung, không trả HTML hay tệp đính kèm', async () => {
    const b64 = (text: string) => Buffer.from(text).toString('base64');
    const mime = [
      `Subject: =?UTF-8?B?${b64('Đơn mới')}?=`,
      'Content-Type: multipart/mixed; boundary="b"',
      '',
      '--b',
      'Content-Type: text/html; charset=UTF-8',
      'Content-Transfer-Encoding: base64',
      '',
      b64('<p>Khách <b>Giả</b></p><script>alert(1)</script>'),
      '--b',
      'Content-Type: application/pdf',
      'Content-Disposition: attachment; filename="a.pdf"',
      'Content-Transfer-Encoding: base64',
      '',
      // Tệp lớn làm thư bị cắt.
      'A'.repeat(300_000),
    ].join('\r\n');
    const id = await seed(hotelA, Buffer.from(mime).subarray(0, 262_144));
    const { body } = await raw('CHUA', id).expect(200);
    expect(body).toMatchObject({
      content: 'Subject: Đơn mới\n\nKhách Giả\n\n[đã bỏ 1 phần]',
      truncated: true,
    });
  });

  it('thư đã xử lý vẫn đọc được; thư bị cắt thì báo; byte không phải UTF-8 không làm lỗi', async () => {
    const id = await seed(hotelA, Buffer.alloc(262_144, 0xff));
    await http()
      .post(`/inbound-emails/${id}/handled`)
      .set(auth('CHUA'))
      .expect(200);
    const { body } = await raw('CHUA', id).expect(200);
    expect(body).toMatchObject({ truncated: true });
  });

  it('chỉ Chủ: vai trò khác 403, kể cả người được cấp quyền duyệt đơn kênh', async () => {
    const id = await seed(hotelA);
    await pool.query(
      `INSERT INTO staff_permissions (staff_id, hotel_id, permission, granted_by)
       SELECT s.id, s.hotel_id, 'approve_channel_bookings', o.id
       FROM staff s JOIN staff o ON o.hotel_id = s.hotel_id AND o.role = 'owner'
       WHERE s.hotel_id = $1 AND s.role <> 'owner'`,
      [hotelA],
    );
    try {
      for (const who of ['QUANLY', 'LETAN', 'KETOAN']) {
        // Có quyền xem hàng chờ, nhưng không có quyền đọc thư gốc.
        expect((await list(who)).length).toBe(1);
        await raw(who, id).expect(403);
      }
    } finally {
      await pool.query('DELETE FROM staff_permissions');
    }
    await raw('QTHT', id).expect(401);
    await http().get(`/inbound-emails/${id}/raw`).expect(401);
    expect(await views(id)).toEqual([]);
  });

  it('thư của khách sạn khác hoặc không rõ khách sạn: 404 như không có', async () => {
    const own = await seed(hotelA);
    const unmatched = await seed(null);
    const missing = '00000000-0000-4000-8000-000000000000';
    const bodies = [];
    for (const [who, id] of [
      ['CHUB', own],
      ['CHUA', unmatched],
      ['CHUA', missing],
    ]) {
      bodies.push((await raw(who, id).expect(404)).body);
      expect(await views(id)).toEqual([]);
    }
    expect(bodies[0]).toEqual(bodies[2]);
    expect(bodies[1]).toEqual(bodies[2]);
    await raw('CHUA', 'sai').expect(400);
  });

  it('quá hạn (dù chưa dọn) hoặc đã xoá: 404, không ghi nhật ký', async () => {
    const id = await seed(hotelA);
    await pool.query(
      "UPDATE inbound_email_raw SET raw_expires_at = now() - interval '1s'",
    );
    const gone = { errorCode: 'raw_email_gone' };
    expect((await raw('CHUA', id).expect(404)).body).toMatchObject(gone);
    await intake.purgeExpiredRaw();
    expect((await raw('CHUA', id).expect(404)).body).toMatchObject(gone);
    expect(await views(id)).toEqual([]);
  });

  it('khách sạn đang bật ẩn danh: 409, không trả nội dung, không ghi nhật ký', async () => {
    const id = await seed(hotelA);
    await anonymous(true);
    const { body, text } = await raw('CHUA', id).expect(409);
    expect(body).toMatchObject({ errorCode: 'guest_anonymous' });
    expect(text).not.toContain('Khách Giả');
    expect(await views(id)).toEqual([]);
  });
});

describe('đọc hộp thư', () => {
  it('chia thư theo mã khách sạn, thư không khớp về quản trị hệ thống; không tạo đơn', async () => {
    const box = new FakeMailbox();
    box.mails = [
      mail('he.thong+KSA@gmail.com', '<a@x>'),
      mail('he.thong+KSB@gmail.com', '<b@x>'),
      mail('he.thong+KHONGCO@gmail.com', '<c@x>'),
      mail('he.thong@gmail.com', '<d@x>'),
    ];
    expect(await poll(box)).toEqual({ saved: 4 });

    expect(await list('CHUA')).toEqual([
      {
        id: expect.any(String),
        receivedAt: RECEIVED.toISOString(),
        sender: 'kenh@example.com',
        messageId: '<a@x>',
        status: 'needs_manual',
        reason: 'not_parsed',
        handledAt: null,
      },
    ]);
    expect((await list('CHUB')).map((e) => e.messageId)).toEqual(['<b@x>']);
    const unmatched = await list('QTHT', PLATFORM);
    expect(
      Object.fromEntries(unmatched.map((e) => [e.messageId, e.reason])),
    ).toEqual({ '<c@x>': 'unknown_hotel_code', '<d@x>': 'no_hotel_code' });
    const { rows } = await pool.query('SELECT 1 FROM bookings');
    expect(rows).toEqual([]);
  });

  it('nhớ UID đã đọc; UIDVALIDITY đổi thì đọc lại mà không ghi trùng', async () => {
    const box = new FakeMailbox();
    box.mails = [mail('he.thong+KSA@gmail.com', '<a@x>')];
    expect(await poll(box)).toEqual({ saved: 1 });
    box.mails.push(
      mail('he.thong+KSA@gmail.com', '<a@x>'),
      mail('he.thong+KSA@gmail.com', '<b@x>'),
    );
    expect(await poll(box)).toEqual({ saved: 1 });
    box.uidValidity = 2;
    expect(await poll(box)).toEqual({ saved: 0 });
    expect(box.cursors).toEqual([
      { uidValidity: null, lastUid: 0 },
      { uidValidity: 1, lastUid: 1 },
      { uidValidity: 1, lastUid: 3 },
    ]);
    expect((await list('CHUA')).length).toBe(2);
  });

  it('cùng một thư gửi cho hai khách sạn thì cả hai đều thấy', async () => {
    const box = new FakeMailbox();
    box.mails = ['KSA', 'KSB', 'KSA'].map((code) =>
      mail(`he.thong+${code}@gmail.com`, '<chung@x>'),
    );
    expect(await poll(box)).toEqual({ saved: 2 });
    expect((await list('CHUA')).length).toBe(1);
    expect((await list('CHUB')).length).toBe(1);
  });

  it('nhiều máy chủ cùng lúc thì chỉ một máy đọc; chưa tới giờ thì không đọc', async () => {
    const box = new FakeMailbox();
    const results = await Promise.all(
      Array.from({ length: 4 }, () => intake.poll(MAILBOX, box)),
    );
    expect(results.filter((r) => r !== null)).toEqual([{ saved: 0 }]);
    expect(await intake.poll(MAILBOX, box)).toBeNull();
    expect(box.cursors.length).toBe(1);
  });

  it('lượt bị treo về sau lượt khác thì không kéo lùi mốc, không ghi trùng', async () => {
    const box = new FakeMailbox();
    box.mails = [mail('he.thong+KSA@gmail.com', '<a@x>')];
    box.beforeReturn = async () => {
      box.beforeReturn = undefined;
      box.mails.push(mail('he.thong+KSA@gmail.com', '<b@x>'));
      expect(await poll(box)).toEqual({ saved: 2 });
    };
    expect(await poll(box)).toEqual({ saved: 0 });
    const { rows } = await pool.query(
      'SELECT last_uid::int AS uid FROM inbound_mailboxes',
    );
    expect(rows).toEqual([{ uid: 2 }]);
  });

  it('thư không đọc được: để lại một dòng cho quản trị hệ thống rồi đi tiếp', async () => {
    const skip: MailboxReader = {
      read: () =>
        Promise.resolve({
          uidValidity: 1,
          lastUid: 1,
          messages: [],
          unreadableUid: 1,
        }),
    };
    expect(await intake.poll(MAILBOX, skip)).toEqual({ saved: 1 });
    expect(await list('QTHT', PLATFORM)).toEqual([
      {
        id: expect.any(String),
        receivedAt: expect.any(String),
        sender: null,
        messageId: expect.stringMatching(/^sha256:/),
        status: 'needs_manual',
        reason: 'unreadable',
        handledAt: null,
      },
    ]);
    const box = new FakeMailbox();
    box.mails = [
      mail('he.thong+KSA@gmail.com', '<a@x>'),
      mail('he.thong+KSA@gmail.com', '<b@x>'),
    ];
    expect(await poll(box)).toEqual({ saved: 1 });
    expect((await list('CHUA')).map((e) => e.messageId)).toEqual(['<b@x>']);
  });

  it('đọc lỗi thì giữ mốc cũ, lượt sau đọc lại', async () => {
    const box = new FakeMailbox();
    box.mails = [mail('he.thong+KSA@gmail.com', '<a@x>')];
    box.beforeReturn = () => Promise.reject(new Error('mat mang'));
    await expect(poll(box)).rejects.toThrow('mat mang');
    box.beforeReturn = undefined;
    expect(await poll(box)).toEqual({ saved: 1 });
  });
});

describe('tình trạng đọc hộp thư', () => {
  const status = async () =>
    (
      await http()
        .get(`${PLATFORM}/mailbox`)
        .set(auth('QTHT'))
        .expect(200)
        .expect('Cache-Control', 'no-store')
    ).body as { stuck: boolean; lastReadAt: string | null };
  const age = (minutes: number) =>
    pool.query(
      'UPDATE inbound_mailboxes SET updated_at = now() - make_interval(mins => $1)',
      [minutes],
    );
  const broken: MailboxReader = {
    read: () => Promise.reject(new Error('mat mang')),
  };

  it('đọc lỗi liên tục quá 10 phút thì báo; hộp trống đọc được là hết báo', async () => {
    const box = new FakeMailbox();
    await poll(box);
    await age(9);
    expect((await status()).stuck).toBe(false);
    await age(11);
    await due();
    await expect(intake.poll(MAILBOX, broken)).rejects.toThrow('mat mang');
    expect(await status()).toEqual({
      stuck: true,
      lastReadAt: expect.any(String),
      misconfigured: false,
    });
    // Không có thư mới, mốc UID đứng yên.
    expect(await poll(box)).toEqual({ saved: 0 });
    expect(await status()).toEqual({
      stuck: false,
      lastReadAt: expect.any(String),
      misconfigured: false,
    });
  });

  it('chưa đọc được lần nào: tính từ lần thử đầu', async () => {
    expect(await status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: false,
    });
    await expect(intake.poll(MAILBOX, broken)).rejects.toThrow('mat mang');
    expect(await status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: false,
    });
    await age(11);
    expect(await status()).toEqual({
      stuck: true,
      lastReadAt: null,
      misconfigured: false,
    });
  });

  it('không tính hộp thư cũ đã thôi dùng; chỉ quản trị hệ thống xem được', async () => {
    await intake.poll('hop.cu@gmail.com', new FakeMailbox());
    await age(60);
    expect(await status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: false,
    });
    await http().get(`${PLATFORM}/mailbox`).set(auth('CHUA')).expect(401);
    await http().get(`${PLATFORM}/mailbox`).expect(401);
  });

  it('cấu hình điền dở: chỉ báo cờ, không kèm giá trị', async () => {
    process.env.INTAKE_IMAP_USER = MAILBOX;
    const { AppModule } = await import('../src/app.module.js');
    let halfApp: INestApplication<App> | undefined;
    try {
      halfApp = (
        await Test.createTestingModule({ imports: [AppModule] })
          .overrideGuard(ThrottlerGuard)
          .useValue({ canActivate: () => true })
          .compile()
      ).createNestApplication<INestApplication<App>>();
      await halfApp.init();
      const { body } = await request(halfApp.getHttpServer())
        .get(`${PLATFORM}/mailbox`)
        .set(auth('QTHT'))
        .expect(200);
      expect(body).toEqual({
        stuck: false,
        lastReadAt: null,
        misconfigured: true,
      });
    } finally {
      delete process.env.INTAKE_IMAP_USER;
      await halfApp?.close();
    }
  });
});

describe('hàng cần xem tay', () => {
  const seed = async () => {
    const box = new FakeMailbox();
    box.mails = [
      mail('he.thong+KSA@gmail.com', '<a@x>'),
      mail('he.thong@gmail.com', '<d@x>'),
    ];
    await poll(box);
    return {
      own: (await list('CHUA'))[0],
      unmatched: (await list('QTHT', PLATFORM))[0],
    };
  };
  const auditOf = async (
    table: 'audit_log' | 'platform_audit_log',
    id: string,
  ) =>
    (
      await pool.query<{ details: object }>(
        `SELECT details FROM ${table}
         WHERE action = 'inbound_email.handled' AND target_id = $1`,
        [id],
      )
    ).rows;

  it('đánh dấu đã xử lý: rời hàng chờ, bấm hai lần chỉ một dòng nhật ký', async () => {
    const { own, unmatched } = await seed();
    for (const [who, url, email, table] of [
      ['CHUA', '/inbound-emails', own, 'audit_log'],
      ['QTHT', PLATFORM, unmatched, 'platform_audit_log'],
    ] as const) {
      const handle = async () =>
        (
          await http()
            .post(`${url}/${email.id}/handled`)
            .set(auth(who))
            .expect(200)
        ).body as Email;
      const [first, second] = await Promise.all([handle(), handle()]);
      expect(first).toMatchObject({ id: email.id, status: 'handled' });
      expect(second).toEqual(first);
      expect(await list(who, url)).toEqual([]);
      expect(await list(who, url, 'handled')).toEqual([first]);
      // Nhật ký không có địa chỉ người gửi.
      expect(await auditOf(table, email.id)).toEqual([
        { details: { reason: email.reason } },
      ]);
    }
  });

  it('không đụng được thư của khách sạn khác hoặc thư không khớp', async () => {
    const { own, unmatched } = await seed();
    const attempt = (who: string, url: string, id: string) =>
      http().post(`${url}/${id}/handled`).set(auth(who));
    await attempt('CHUB', '/inbound-emails', own.id).expect(404);
    await attempt('CHUA', '/inbound-emails', unmatched.id).expect(404);
    await attempt('QTHT', PLATFORM, own.id).expect(404);
    await attempt('CHUA', '/inbound-emails', 'sai').expect(400);
    expect((await list('CHUA')).length).toBe(1);
    expect((await list('QTHT', PLATFORM)).length).toBe(1);
  });

  it('lễ tân chỉ được khi Chủ cấp quyền; sai loại tài khoản thì 401', async () => {
    const { own } = await seed();
    const get = (who: string, url: string) => http().get(url).set(auth(who));
    await get('LETAN', '/inbound-emails').expect(403);
    await http()
      .post(`/inbound-emails/${own.id}/handled`)
      .set(auth('LETAN'))
      .expect(403);
    await get('CHUA', PLATFORM).expect(401);
    await get('QTHT', '/inbound-emails').expect(401);
    await http().get('/inbound-emails').expect(401);
    await get('CHUA', '/inbound-emails?status=la').expect(400);
  });

  it('hàng chờ xếp thư mới trước, để thư rác cũ không đẩy đơn mới khỏi danh sách', async () => {
    await pool.query(
      `INSERT INTO inbound_emails (hotel_id, message_id, uid_validity, uid, received_at, reason)
       VALUES ($1, '<cu@x>', 1, 1, now() - interval '1 day', 'not_parsed'),
              ($1, '<moi@x>', 1, 2, now(), 'not_parsed')`,
      [hotelB],
    );
    const items = await list('CHUB');
    expect(items.map((e) => e.messageId)).toEqual(['<moi@x>', '<cu@x>']);
  });

  it('database tự chặn dòng sai chủ', async () => {
    const insert = (hotelId: string | null, reason: string) =>
      pool.query(
        `INSERT INTO inbound_emails (hotel_id, message_id, uid_validity, uid, received_at, reason)
         VALUES ($1, '<z@x>', 1, 1, now(), $2)`,
        [hotelId, reason],
      );
    await expect(insert(null, 'not_parsed')).rejects.toMatchObject({
      constraint: 'inbound_emails_reason_hotel',
    });
    await insert(null, 'no_hotel_code');
    await expect(insert(null, 'no_hotel_code')).rejects.toMatchObject({
      constraint: 'inbound_emails_message_key',
    });
    await insert(hotelB, 'not_parsed');
    await expect(
      pool.query(
        `UPDATE inbound_emails SET status = 'handled', handled_at = now()
         WHERE hotel_id = $1`,
        [hotelB],
      ),
    ).rejects.toMatchObject({ constraint: 'inbound_emails_handled' });
  });
});
