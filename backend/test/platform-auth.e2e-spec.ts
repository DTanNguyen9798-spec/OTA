import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let ownerToken: string;
let platformAdmins: PlatformAdminService;

const http = () => request(app.getHttpServer());
const bearer = (token: string) => ({ Authorization: `Bearer ${token}` });
const platformAudit = async () =>
  (
    await pool.query<{ action: string; actor_id: string | null }>(
      'SELECT action, actor_id FROM platform_audit_log ORDER BY id',
    )
  ).rows;
const adminId = async (code: string) =>
  (
    await pool.query<{ id: string }>(
      'SELECT id FROM platform_admins WHERE code = $1',
      [code],
    )
  ).rows[0].id;

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
  );
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, 'CHU', 'CHU', 'owner', $2, false)`,
    [rows[0].id, await hasher.hash(PASSWORD)],
  );

  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();

  const login = await http()
    .post('/auth/login')
    .send({ hotelCode: 'KSA', staffCode: 'CHU', password: PASSWORD })
    .expect(200);
  ownerToken = (login.body as { token: string }).token;
  platformAdmins = app.get(PlatformAdminService);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('phiên web quản trị hệ thống', () => {
  it('GET /platform/me: trả mã, tên, hạn phiên; không lộ id phiên', async () => {
    const { token, expiresAt } = await platformAdmins.grant({
      code: 'QTME',
      displayName: 'Quản trị Me',
    });
    const response = await http()
      .get('/platform/me')
      .set(bearer(token))
      .expect(200);
    expect(response.body).toEqual({
      code: 'QTME',
      displayName: 'Quản trị Me',
      expiresAt: expiresAt.toISOString(),
    });
  });

  it('token nhân viên khách sạn (kể cả chủ), token sai, không token: 401', async () => {
    await http().get('/platform/me').set(bearer(ownerToken)).expect(401);
    await http().post('/platform/logout').set(bearer(ownerToken)).expect(401);
    await http().get('/platform/me').set(bearer('pa_sai')).expect(401);
    await http().get('/platform/me').expect(401);
    await http().post('/platform/logout').expect(401);
  });

  it('token quản trị không dùng được ở route khách sạn', async () => {
    const { token } = await platformAdmins.grant({
      code: 'QTKS',
      displayName: 'Quản trị KS',
    });
    await http().get('/auth/me').set(bearer(token)).expect(401);
  });

  it('đăng xuất thu hồi đúng phiên đang dùng và ghi nhật ký hệ thống một lần', async () => {
    const { token } = await platformAdmins.grant({
      code: 'QTOUT',
      displayName: 'Quản trị Out',
    });
    const id = await adminId('QTOUT');
    const before = (await platformAudit()).length;

    await http().post('/platform/logout').set(bearer(token)).expect(204);
    expect((await platformAudit()).slice(before)).toEqual([
      { action: 'platform_admin.logged_out', actor_id: id },
    ]);

    await http().get('/platform/me').set(bearer(token)).expect(401);
    await http().get('/platform/guest-privacy').set(bearer(token)).expect(401);
    await http().post('/platform/logout').set(bearer(token)).expect(401);
    expect((await platformAudit()).length).toBe(before + 1);
  });

  it('đăng xuất một người không đụng phiên của người khác', async () => {
    const a = await platformAdmins.grant({ code: 'QTA', displayName: 'A' });
    const b = await platformAdmins.grant({ code: 'QTB', displayName: 'B' });
    await http().post('/platform/logout').set(bearer(a.token)).expect(204);
    await http().get('/platform/me').set(bearer(b.token)).expect(200);
  });

  it('GET /platform/audit-log: mới nhất trước, phân trang, không trả details', async () => {
    const { token } = await platformAdmins.grant({
      code: 'QTLOG',
      displayName: 'Quản trị Log',
    });
    const id = await adminId('QTLOG');
    await pool.query(
      `INSERT INTO platform_audit_log (actor_id, action, target_type, target_id, details)
       VALUES ($1, 'channel_sender.created', 'channel', 'g2j', '{"address":"a@example.test"}')`,
      [id],
    );
    const list = async (query: string) =>
      (
        await http()
          .get(`/platform/audit-log${query}`)
          .set(bearer(token))
          .expect(200)
      ).body as { id: string }[];

    const [newest] = await list('?limit=1');
    expect(newest).toEqual({
      id: expect.any(String) as string,
      at: expect.any(String) as string,
      action: 'channel_sender.created',
      actorCode: 'QTLOG',
      targetType: 'channel',
      targetId: 'g2j',
    });
    // Dòng cấp quyền chạy bằng lệnh máy chủ: không có người làm.
    const [older] = await list(`?limit=1&before=${newest.id}`);
    expect(older).toMatchObject({
      action: 'platform_admin.granted',
      actorCode: null,
      targetId: id,
    });

    for (const query of ['?limit=0', '?limit=201', '?before=abc']) {
      await http()
        .get(`/platform/audit-log${query}`)
        .set(bearer(token))
        .expect(400);
    }
    await http().get('/platform/audit-log').set(bearer(ownerToken)).expect(401);
    await http().get('/platform/audit-log').expect(401);
  });

  it('thôi quyền thì token cũ hết dùng được', async () => {
    const { token } = await platformAdmins.grant({
      code: 'QTREV',
      displayName: 'Quản trị Rev',
    });
    await platformAdmins.revoke('QTREV');
    await http().get('/platform/me').set(bearer(token)).expect(401);
  });
});
