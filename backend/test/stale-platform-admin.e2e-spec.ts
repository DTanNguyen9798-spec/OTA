// Yêu cầu `/platform/...` đã qua cửa kiểm phiên mà quản trị bị thôi quyền hoặc cấp lại phiên
// trong lúc chờ khoá: bị từ chối và không ghi gì (`lockPlatformActor`). Kèm thứ tự khoá.
import { randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const ADMIN = { code: 'QTHT', displayName: 'Quản trị' };
const BOOKING_CODE = 'ABC234';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let platformAdmins: PlatformAdminService;
let adminId: string;
let token: string;
let seq = 0;

type Method = 'post' | 'put' | 'patch' | 'delete';
type Send = () => Promise<request.Response>;

const send = (method: Method, path: string, body?: object) => {
  const req = request(app.getHttpServer())
    [method](`/platform${path}`)
    .set('Authorization', `Bearer ${token}`);
  // `.then` để gửi đi ngay, không đợi tới lúc await.
  return (body ? req.send(body) : req).then((r) => r);
};

const blockedBy = async (pid: number) =>
  (
    await pool.query<{ pid: number }>(
      'SELECT pid FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
      [pid],
    )
  ).rows.map((r) => r.pid);

const waitBlockedBy = (pid: number) =>
  vi.waitFor(
    async () => {
      const pids = await blockedBy(pid);
      expect(pids).toHaveLength(1);
      return pids[0];
    },
    { timeout: 3_000, interval: 20 },
  );

/** Chạy `work` với một transaction đang mở ngoài app. */
async function withTx(
  work: (client: pg.PoolClient, pid: number) => Promise<void>,
) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const { rows } = await client.query<{ pid: number }>(
      'SELECT pg_backend_pid() AS pid',
    );
    await work(client, rows[0].pid);
  } finally {
    await client.query('ROLLBACK');
    client.release();
  }
}

/** Mọi dữ liệu các route dưới đây có thể ghi. */
async function snapshot() {
  const { rows } = await pool.query(
    `SELECT
       (SELECT jsonb_agg(a ORDER BY a.id) FROM areas a) AS areas,
       (SELECT jsonb_agg(h) FROM hotels h) AS hotels,
       (SELECT jsonb_agg(c ORDER BY c.code) FROM channels c) AS channels,
       (SELECT jsonb_agg(t ORDER BY t.channel_code, t.effective_from) FROM channel_terms t) AS terms,
       (SELECT jsonb_agg(m ORDER BY m.id) FROM channel_room_map m) AS maps,
       (SELECT jsonb_agg(s ORDER BY s.id) FROM channel_senders s) AS senders,
       (SELECT jsonb_agg(p) FROM platform_settings p) AS settings,
       (SELECT jsonb_agg(r) FROM guest_no_show_resets r) AS resets,
       (SELECT jsonb_agg(e ORDER BY e.id) FROM inbound_emails e) AS emails,
       (SELECT count(*) FROM platform_audit_log) AS audit`,
  );
  return rows[0] as unknown;
}

const created = async (path: string, body: object) => {
  const response = await send('post', path, body);
  expect(response.status).toBe(201);
  return (response.body as { id: string }).id;
};
const areaBody = () => ({ name: `Khu ${++seq}` });
const mapBody = () => ({
  channelCode: 'g2j',
  externalName: `Phong ${++seq}`,
  roomTypeCode: 'STANDARD',
});
const senderBody = () => ({
  channelCode: 'g2j',
  address: `don${++seq}@kenh.example`,
  dkimDomain: 'kenh.example',
});
const now = (run: Send) => Promise.resolve(run);

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  platformAdmins = app.get(PlatformAdminService);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
  );
  await pool.query(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard'), ($1, 'VIP', 'VIP')`,
    [rows[0].id],
  );
  await pool.query(
    `INSERT INTO bookings (hotel_id, code, channel_code, status, device_hash, hold_expires_at)
     VALUES ($1, $2, 'direct', 'held', $3, now() + interval '10 minutes')`,
    [rows[0].id, BOOKING_CODE, randomBytes(32)],
  );
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  token = (await platformAdmins.grant(ADMIN)).token;
  adminId = (
    await pool.query<{ id: string }>(
      'SELECT id FROM platform_admins WHERE code = $1',
      [ADMIN.code],
    )
  ).rows[0].id;
});

/** Chuẩn bị dữ liệu rồi trả lệnh gửi. */
const cases: [string, () => Promise<Send>][] = [
  [
    'thêm khu vực',
    () => {
      const body = areaBody();
      return now(() => send('post', '/areas', body));
    },
  ],
  [
    'sửa khu vực',
    async () => {
      const id = await created('/areas', areaBody());
      return () => send('patch', `/areas/${id}`, { sortOrder: 9 });
    },
  ],
  [
    'xoá khu vực',
    async () => {
      const id = await created('/areas', areaBody());
      return () => send('delete', `/areas/${id}`);
    },
  ],
  [
    'vị trí khách sạn',
    () =>
      now(() => send('put', '/hotels/KSA/location', { lat: 10.7, lng: 106.7 })),
  ],
  [
    'thêm kênh',
    () => now(() => send('post', '/channels', { code: 'thu', name: 'Thử' })),
  ],
  [
    'sửa kênh',
    () => now(() => send('patch', '/channels/g2j', { name: 'G2J mới' })),
  ],
  [
    'thêm điều khoản kênh',
    () =>
      now(() =>
        send('post', '/hotels/KSA/channel-terms', {
          channelCode: 'g2j',
          effectiveFrom: '2099-01-01',
          commissionBps: 1_000,
          serviceFeeVnd: null,
          settlementCycle: 'monthly',
          freeCancelMinutes: 60,
        }),
      ),
  ],
  [
    'thêm hạng phòng kênh',
    () => {
      const body = mapBody();
      return now(() => send('post', '/hotels/KSA/channel-room-map', body));
    },
  ],
  [
    'sửa hạng phòng kênh',
    async () => {
      const path = '/hotels/KSA/channel-room-map';
      const id = await created(path, mapBody());
      return () => send('patch', `${path}/${id}`, { roomTypeCode: 'VIP' });
    },
  ],
  [
    'xoá hạng phòng kênh',
    async () => {
      const path = '/hotels/KSA/channel-room-map';
      const id = await created(path, mapBody());
      return () => send('delete', `${path}/${id}`);
    },
  ],
  [
    'thêm người gửi',
    () => {
      const body = senderBody();
      return now(() => send('post', '/channel-senders', body));
    },
  ],
  [
    'sửa người gửi',
    async () => {
      const id = await created('/channel-senders', senderBody());
      return () => send('patch', `/channel-senders/${id}`, { isActive: false });
    },
  ],
  [
    'ẩn danh app Khách',
    async () => {
      const { rows } = await pool.query<{ on: boolean }>(
        'SELECT guest_app_anonymous AS on FROM platform_settings WHERE id',
      );
      return () => send('patch', '/guest-privacy', { anonymous: !rows[0].on });
    },
  ],
  [
    'mở chặn máy khách',
    () =>
      now(() =>
        send('post', '/guest-devices/unblock', {
          hotelCode: 'KSA',
          bookingCode: BOOKING_CODE,
        }),
      ),
  ],
  [
    'xử lý thư đến',
    async () => {
      const { rows } = await pool.query<{ id: string }>(
        `INSERT INTO inbound_emails (message_id, uid_validity, uid, received_at, reason)
         VALUES ('<thu@x>', 1, 1, now(), 'no_hotel_code') RETURNING id`,
      );
      return () => send('post', `/inbound-emails/${rows[0].id}/handled`);
    },
  ],
];

describe('thu hồi trong lúc yêu cầu đang chờ khoá', () => {
  it.each(cases)(
    '%s: thôi quyền, thu hồi phiên đều 401 và không ghi gì',
    async (_name, prepare) => {
      const run = await prepare();
      const before = await snapshot();
      for (const [change, restore] of [
        [
          'UPDATE platform_admins SET is_active = false WHERE id = $1',
          'UPDATE platform_admins SET is_active = true WHERE id = $1',
        ],
        [
          `UPDATE platform_admin_sessions SET revoked_at = now()
           WHERE admin_id = $1 AND revoked_at IS NULL`,
          `UPDATE platform_admin_sessions SET revoked_at = NULL
           WHERE admin_id = $1 AND expires_at = (SELECT max(expires_at)
             FROM platform_admin_sessions WHERE admin_id = $1)`,
        ],
      ]) {
        await withTx(async (client, pid) => {
          // Như grant/revoke: giữ dòng người trước, rồi mới sửa phiên.
          await client.query(
            'SELECT 1 FROM platform_admins WHERE id = $1 FOR NO KEY UPDATE',
            [adminId],
          );
          await client.query(change, [adminId]);
          const pending = run();
          await waitBlockedBy(pid);
          await client.query('COMMIT');
          expect((await pending).status).toBe(401);
        });
        expect(await snapshot()).toEqual(before);
        await pool.query(restore, [adminId]);
      }
      // Còn quyền thì đúng lệnh đó vẫn chạy và có ghi.
      expect([200, 201]).toContain((await run()).status);
      expect(await snapshot()).not.toEqual(before);
    },
  );
});

describe('thứ tự khoá', () => {
  it.each([
    ['revoke', () => platformAdmins.revoke(ADMIN.code)],
    ['grant', () => platformAdmins.grant(ADMIN)],
  ] as [string, () => Promise<unknown>][])(
    '%s chờ lệnh ghi đang dở xong, không deadlock; lệnh sau bị 401',
    async (_name, command) => {
      const id = await created('/areas', areaBody());
      const patch = (sortOrder: number) =>
        send('patch', `/areas/${id}`, { sortOrder });
      let done: Promise<unknown> = Promise.resolve();
      await withTx(async (client, pid) => {
        await client.query('SELECT 1 FROM areas WHERE id = $1 FOR UPDATE', [
          id,
        ]);
        const writing = patch(5);
        const writer = await waitBlockedBy(pid);
        // Lệnh ghi đang giữ dòng quản trị: grant/revoke phải chờ nó, kể cả lúc nó ghi nhật ký.
        done = command();
        await waitBlockedBy(writer);
        await client.query('COMMIT');
        expect((await writing).status).toBe(200);
      });
      await done;
      expect((await patch(6)).status).toBe(401);
      const { rows } = await pool.query(
        'SELECT sort_order AS n FROM areas WHERE id = $1',
        [id],
      );
      expect(rows).toEqual([{ n: 5 }]);
    },
  );

  it('hai việc của cùng một quản trị không chờ nhau', async () => {
    const id = await created('/areas', areaBody());
    await withTx(async (client, pid) => {
      await client.query('SELECT 1 FROM areas WHERE id = $1 FOR UPDATE', [id]);
      const waiting = send('patch', `/areas/${id}`, { sortOrder: 5 });
      await waitBlockedBy(pid);
      expect((await send('post', '/areas', areaBody())).status).toBe(201);
      await client.query('COMMIT');
      expect((await waiting).status).toBe(200);
    });
  });

  it('đăng xuất trong lúc grant đang chạy: không deadlock, không ghi nhật ký đăng xuất', async () => {
    await withTx(async (client, pid) => {
      // Đúng thứ tự khoá của grant: dòng người, rồi các phiên.
      await client.query(
        'SELECT 1 FROM platform_admins WHERE id = $1 FOR UPDATE',
        [adminId],
      );
      const leaving = send('post', '/logout');
      await waitBlockedBy(pid);
      // Dưới deadlock_timeout (1s): app tự thử lại sau deadlock nên chờ lâu hơn sẽ che lỗi.
      await client.query(`SET LOCAL lock_timeout = '500ms'`);
      await client.query(
        `UPDATE platform_admin_sessions SET revoked_at = now()
         WHERE admin_id = $1 AND revoked_at IS NULL`,
        [adminId],
      );
      await client.query('COMMIT');
      expect((await leaving).status).toBe(204);
    });
    const { rows } = await pool.query(
      `SELECT 1 FROM platform_audit_log WHERE action = 'platform_admin.logged_out'`,
    );
    expect(rows).toHaveLength(0);
  });
});
