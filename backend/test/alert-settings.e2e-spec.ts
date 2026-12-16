import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { AlertSettingsView } from '../src/alert/alert-settings.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const PATH = '/hotel/alert-settings';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Record<string, string> = {};
/** Nhật ký chỉ thêm, không xoá được: mỗi test chỉ xem dòng ghi sau mốc này. */
let auditFrom = 0;

const call = (token: string, method: 'get' | 'patch', body?: object) =>
  request(app.getHttpServer())
    [method](PATH)
    .set('Authorization', `Bearer ${token}`)
    .send(body);

const view = (response: request.Response) =>
  response.body as Omit<AlertSettingsView, 'enabledAt'> & {
    enabledAt: string | null;
  };

const settingsRow = async (hotelId: string) =>
  (
    await pool.query<{ enabledAt: Date | null; dailyLimit: number | null }>(
      `SELECT enabled_at AS "enabledAt", daily_limit AS "dailyLimit"
       FROM hotel_alert_settings WHERE hotel_id = $1`,
      [hotelId],
    )
  ).rows[0];

const audits = async () =>
  (
    await pool.query<{ action: string; hotelId: string; details: object }>(
      `SELECT action, hotel_id AS "hotelId", details FROM audit_log
       WHERE action = 'hotel.alert_settings_updated' AND id > $1 ORDER BY id`,
      [auditFrom],
    )
  ).rows;

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hash = await new PasswordHasher({ logN: 10 }).hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = [rows[0].id, rows[1].id];
  const people: [string, string, string, StaffRole][] = [
    ['A_CHU', hotelA, 'CHU', 'owner'],
    ['A_QL', hotelA, 'QL', 'manager'],
    ['A_LT', hotelA, 'LT', 'receptionist'],
    ['A_KT', hotelA, 'KT', 'accountant'],
    ['B_CHU', hotelB, 'CHU', 'owner'],
  ];
  for (const [, hotelId, code, role] of people) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, hash],
    );
  }
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(new PasswordHasher({ logN: 10 }))
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  for (const [name, , code] of people) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: `KS${name[0]}`, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[name] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query('DELETE FROM hotel_alert_settings');
  const { rows } = await pool.query<{ max: string | null }>(
    'SELECT max(id)::text AS max FROM audit_log',
  );
  auditFrom = Number(rows[0].max ?? 0);
});

describe('quyen', () => {
  it('chua dang nhap thi 401', async () => {
    await request(app.getHttpServer()).get(PATH).expect(401);
  });

  it('le tan xem duoc nhung khong sua duoc; ke toan khong xem duoc', async () => {
    await call(tokens.A_LT, 'get').expect(200);
    await call(tokens.A_LT, 'patch', { enabled: true }).expect(403);
    await call(tokens.A_KT, 'get').expect(403);
    await call(tokens.A_KT, 'patch', { enabled: true }).expect(403);
    expect(await settingsRow(hotelA)).toBeUndefined();
  });

  it.each(['A_CHU', 'A_QL'])('%s sua duoc', async (who) => {
    await call(tokens[who], 'patch', { dailyLimit: 3 }).expect(200);
  });
});

describe('xem', () => {
  it('chua co dong: tat, han muc theo cau hinh may chu', async () => {
    const body = view(await call(tokens.A_CHU, 'get').expect(200));
    expect(body).toEqual({
      enabled: false,
      enabledAt: null,
      dailyLimit: null,
      defaultDailyLimit: body.defaultDailyLimit,
      effectiveDailyLimit: body.defaultDailyLimit,
      usedToday: 0,
      limitReached: false,
      providerConfigured: false,
    });
    expect(body.defaultDailyLimit).toBeGreaterThan(0);
  });
});

describe('sua', () => {
  it('bat dat enabled_at bang gio may chu, bat lai giu moc cu, tat ve NULL', async () => {
    const on = view(
      await call(tokens.A_CHU, 'patch', { enabled: true }).expect(200),
    );
    expect(on.enabled).toBe(true);
    const first = (await settingsRow(hotelA)).enabledAt;
    expect(first).not.toBeNull();
    expect(new Date(on.enabledAt!).getTime()).toBe(first!.getTime());

    await call(tokens.A_QL, 'patch', { enabled: true }).expect(200);
    expect((await settingsRow(hotelA)).enabledAt!.getTime()).toBe(
      first!.getTime(),
    );

    const off = view(
      await call(tokens.A_CHU, 'patch', { enabled: false }).expect(200),
    );
    expect(off).toMatchObject({ enabled: false, enabledAt: null });
    expect((await settingsRow(hotelA)).enabledAt).toBeNull();

    // Chỉ ghi khi có đổi thật.
    expect((await audits()).map((a) => a.details)).toEqual([
      { enabledFrom: false, enabledTo: true },
      { enabledFrom: true, enabledTo: false },
    ]);
  });

  it('sua han muc, ve null theo cau hinh; ghi nhat ky gia tri cu va moi', async () => {
    const set = view(
      await call(tokens.A_CHU, 'patch', { dailyLimit: 5 }).expect(200),
    );
    expect(set).toMatchObject({
      enabled: false,
      dailyLimit: 5,
      effectiveDailyLimit: 5,
    });
    await call(tokens.A_CHU, 'patch', { dailyLimit: 5 }).expect(200);
    const back = view(
      await call(tokens.A_CHU, 'patch', { dailyLimit: null }).expect(200),
    );
    expect(back.dailyLimit).toBeNull();
    expect(back.effectiveDailyLimit).toBe(back.defaultDailyLimit);
    const logged = await audits();
    expect(logged.map((a) => a.details)).toEqual([
      { dailyLimitFrom: null, dailyLimitTo: 5 },
      { dailyLimitFrom: 5, dailyLimitTo: null },
    ]);
    expect(logged.every((a) => a.hotelId === hotelA)).toBe(true);
  });

  it('khong doi gi: khong ghi nhat ky', async () => {
    await call(tokens.A_CHU, 'patch', { enabled: false }).expect(200);
    await call(tokens.A_CHU, 'patch', { dailyLimit: null }).expect(200);
    expect(await audits()).toEqual([]);
  });

  it('bat va han muc 0: bao da cham han muc', async () => {
    const body = view(
      await call(tokens.A_CHU, 'patch', {
        enabled: true,
        dailyLimit: 0,
      }).expect(200),
    );
    expect(body).toMatchObject({
      enabled: true,
      usedToday: 0,
      limitReached: true,
    });
    const seen = view(await call(tokens.A_LT, 'get').expect(200));
    expect(seen.limitReached).toBe(true);
  });

  it.each([
    [{}],
    [{ dailyLimit: 1001 }],
    [{ dailyLimit: -1 }],
    [{ enabled: 'yes' }],
    [{ enabledAt: '2026-01-01T00:00:00Z' }],
  ])('sai %j thi 400', async (body) => {
    await call(tokens.A_CHU, 'patch', body).expect(400);
  });

  it('chi sua khach san cua minh', async () => {
    await call(tokens.B_CHU, 'patch', { enabled: true, dailyLimit: 7 }).expect(
      200,
    );
    expect(await settingsRow(hotelA)).toBeUndefined();
    expect(view(await call(tokens.A_CHU, 'get').expect(200)).enabled).toBe(
      false,
    );
    expect((await settingsRow(hotelB)).dailyLimit).toBe(7);
  });
});
