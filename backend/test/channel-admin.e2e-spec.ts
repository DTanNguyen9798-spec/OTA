import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let roomTypeId: string;
let roomId: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const channelAudit = async () =>
  (
    await pool.query<{
      action: string;
      actor_id: string | null;
      target_type: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_type, target_id, details
       FROM platform_audit_log WHERE action LIKE 'channel.%' ORDER BY id`,
    )
  ).rows;
const channelRow = async (code: string) =>
  (
    await pool.query<{
      name: string;
      is_active: boolean;
      has_external_code: boolean;
      is_messaging: boolean;
    }>(
      `SELECT name, is_active, has_external_code, is_messaging
       FROM channels WHERE code = $1`,
      [code],
    )
  ).rows[0];

let slot = 0;
/** Mỗi lần giữ chỗ một khung giờ khác để không đụng nhau. */
const holdBody = (channelCode: string) => {
  const date = futureDate(slot++);
  return {
    channelCode,
    rooms: [
      {
        roomTypeId,
        stayType: 'hour',
        startsAt: `${date}T14:00:00+07:00`,
        endsAt: `${date}T16:00:00+07:00`,
      },
    ],
  };
};
const hold = (channelCode: string) =>
  http().post('/bookings').set(auth('LT')).send(holdBody(channelCode));

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
  );
  const hotelId = rows[0].id;
  roomTypeId = (
    await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
      [hotelId],
    )
  ).rows[0].id;
  roomId = (
    await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '101') RETURNING id`,
      [hotelId, roomTypeId],
    )
  ).rows[0].id;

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

  const passwordHash = await hasher.hash(PASSWORD);
  for (const [code, role] of [
    ['CHU', 'owner'],
    ['LT', 'receptionist'],
  ]) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, passwordHash],
    );
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode: 'KSA', staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }

  const platformAdmins = app.get(PlatformAdminService);
  tokens.QTHT = (
    await platformAdmins.grant({ code: 'QTHT', displayName: 'Quản trị' })
  ).token;
  ids.QTHT = (
    await pool.query<{ id: string }>(
      "SELECT id FROM platform_admins WHERE code = 'QTHT'",
    )
  ).rows[0].id;
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('quản trị kênh', () => {
  it('liệt kê kênh có sẵn; kênh app Khách và tại quầy đánh dấu hệ thống', async () => {
    const { body } = await http()
      .get('/platform/channels')
      .set(auth('QTHT'))
      .expect(200);
    const list = body as {
      code: string;
      system: boolean;
      isActive: boolean;
      hasExternalCode: boolean;
      isMessaging: boolean;
    }[];
    expect(list.map((c) => c.code).toSorted()).toEqual([
      'direct',
      'ez_agoda',
      'ez_booking',
      'ez_tiket',
      'ez_trip',
      'facebook',
      'g2j',
      'other',
      'walk_in',
      'zalo',
    ]);
    expect(list.filter((c) => c.system).map((c) => c.code)).toEqual(
      expect.arrayContaining(['direct', 'walk_in']),
    );
    expect(list.filter((c) => c.system)).toHaveLength(2);
    expect(list.every((c) => c.isActive)).toBe(true);
    // Chỉ Zalo, Facebook có sẵn cờ kênh nhắn tin.
    expect(
      list
        .filter((c) => c.isMessaging)
        .map((c) => c.code)
        .toSorted(),
    ).toEqual(['facebook', 'zalo']);
    expect(list.find((c) => c.code === 'g2j')).toEqual({
      code: 'g2j',
      name: 'G2J',
      hasExternalCode: true,
      isMessaging: false,
      isActive: true,
      system: false,
    });
  });

  it('thêm kênh mới, ghi nhật ký; lễ tân đặt được và nhập mã đơn của kênh', async () => {
    const created = await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'traveloka', name: ' Trave  loka ', hasExternalCode: true })
      .expect(201);
    expect(created.body).toEqual({
      code: 'traveloka',
      name: 'Trave loka',
      hasExternalCode: true,
      isMessaging: false,
      isActive: true,
      system: false,
    });
    await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'kynp', name: 'KYNP' })
      .expect(201);
    expect(await channelAudit()).toEqual([
      {
        action: 'channel.created',
        actor_id: ids.QTHT,
        target_type: 'channel',
        target_id: 'traveloka',
        details: {
          name: 'Trave loka',
          hasExternalCode: true,
          isMessaging: false,
        },
      },
      {
        action: 'channel.created',
        actor_id: ids.QTHT,
        target_type: 'channel',
        target_id: 'kynp',
        details: { name: 'KYNP', hasExternalCode: false, isMessaging: false },
      },
    ]);

    const held = await hold('traveloka').expect(201);
    const bookingId = (held.body as { bookingId: string }).bookingId;
    await http()
      .post(`/bookings/${bookingId}/confirm`)
      .set(auth('LT'))
      .send({ externalCode: 'TV-1' })
      .expect(200);
    expect(
      (
        await pool.query(
          'SELECT channel_code, external_code FROM bookings WHERE id = $1',
          [bookingId],
        )
      ).rows,
    ).toEqual([{ channel_code: 'traveloka', external_code: 'TV-1' }]);
  });

  it('mã hoặc tên trùng (tên không phân biệt hoa thường) thì 409, không ghi gì', async () => {
    const before = await channelAudit();
    const code = await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'g2j', name: 'G2J mới' })
      .expect(409);
    expect(code.body).toMatchObject({
      errorCode: 'channel_code_taken',
      message: 'Mã kênh đã có, hãy chọn mã khác',
    });
    const name = await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'g2j_moi', name: 'g2j' })
      .expect(409);
    expect(name.body).toMatchObject({ errorCode: 'channel_name_taken' });
    const renamed = await http()
      .patch('/platform/channels/kynp')
      .set(auth('QTHT'))
      .send({ name: 'ZALO' })
      .expect(409);
    expect(renamed.body).toMatchObject({ errorCode: 'channel_name_taken' });
    expect(await channelAudit()).toEqual(before);
    expect((await channelRow('kynp')).name).toBe('KYNP');
  });

  it('đổi tên, nhật ký ghi cũ và mới; gửi lại y hệt thì không ghi', async () => {
    const response = await http()
      .patch('/platform/channels/kynp')
      .set(auth('QTHT'))
      .send({ name: 'Kênh KYNP' })
      .expect(200);
    expect(response.body).toMatchObject({ code: 'kynp', name: 'Kênh KYNP' });
    await http()
      .patch('/platform/channels/kynp')
      .set(auth('QTHT'))
      .send({ name: 'Kênh KYNP', isActive: true })
      .expect(200);
    expect((await channelAudit()).slice(2)).toEqual([
      {
        action: 'channel.updated',
        actor_id: ids.QTHT,
        target_type: 'channel',
        target_id: 'kynp',
        details: { nameFrom: 'KYNP', nameTo: 'Kênh KYNP' },
      },
    ]);
  });

  it('tắt kênh: chặn booking mới, booking đang giữ vẫn xác nhận được; bật lại thì đặt được', async () => {
    const held = await hold('kynp').expect(201);
    const pending = (held.body as { bookingId: string }).bookingId;

    const off = await http()
      .patch('/platform/channels/kynp')
      .set(auth('QTHT'))
      .send({ isActive: false })
      .expect(200);
    expect(off.body).toMatchObject({ code: 'kynp', isActive: false });
    expect((await channelAudit()).at(-1)).toEqual({
      action: 'channel.updated',
      actor_id: ids.QTHT,
      target_type: 'channel',
      target_id: 'kynp',
      details: { isActiveFrom: true, isActiveTo: false },
    });

    const bookings = async () =>
      (await pool.query('SELECT 1 FROM bookings')).rowCount;
    const count = await bookings();
    const refused = await hold('kynp').expect(400);
    expect(refused.body).toMatchObject({
      message: 'Kênh này đã tắt, không nhận booking mới',
    });
    expect(await bookings()).toBe(count);

    await http()
      .post(`/bookings/${pending}/confirm`)
      .set(auth('LT'))
      .send({})
      .expect(200);

    // Kênh đã tắt vẫn hiện trong danh sách, xếp sau kênh đang bật.
    const list = (
      await http().get('/platform/channels').set(auth('QTHT')).expect(200)
    ).body as { code: string; isActive: boolean }[];
    expect(list.at(-1)).toMatchObject({ code: 'kynp', isActive: false });

    await http()
      .patch('/platform/channels/kynp')
      .set(auth('QTHT'))
      .send({ isActive: true })
      .expect(200);
    await hold('kynp').expect(201);
  });

  it('không tắt được kênh app Khách và tại quầy; tại quầy vẫn nhận khách', async () => {
    const before = await channelAudit();
    for (const code of ['direct', 'walk_in']) {
      const response = await http()
        .patch(`/platform/channels/${code}`)
        .set(auth('QTHT'))
        .send({ isActive: false })
        .expect(409);
      expect(response.body).toMatchObject({ errorCode: 'channel_required' });
      expect((await channelRow(code)).is_active).toBe(true);
    }
    expect(await channelAudit()).toEqual(before);
    // Đổi tên kênh hệ thống thì được.
    await http()
      .patch('/platform/channels/walk_in')
      .set(auth('QTHT'))
      .send({ name: 'Khách tại quầy' })
      .expect(200);
    await http()
      .post('/bookings/walk-in')
      .set(auth('LT'))
      .send({
        roomId,
        stayType: 'hour',
        endsAt: new Date(Date.now() + 60 * 60_000).toISOString(),
      })
      .expect(201);
  });

  it('không đổi mã, không đổi "có mã đơn", "kênh nhắn tin"; kênh không có 404; dữ liệu sai 400', async () => {
    const before = await channelAudit();
    for (const body of [
      { code: 'kynp2' },
      { hasExternalCode: true },
      { isMessaging: true },
      { name: 'X', isMessaging: false },
      { name: 'X', code: 'kynp2' },
      {},
      { name: '  ' },
      { isActive: 'false' },
    ]) {
      await http()
        .patch('/platform/channels/kynp')
        .set(auth('QTHT'))
        .send(body)
        .expect(400);
    }
    await http()
      .patch('/platform/channels/khong_co')
      .set(auth('QTHT'))
      .send({ name: 'X' })
      .expect(404);
    await http()
      .patch('/platform/channels/KYNP')
      .set(auth('QTHT'))
      .send({ name: 'X' })
      .expect(400);
    for (const body of [
      { code: 'Agoda', name: 'Agoda' },
      { code: 'a', name: 'A' },
      { code: 'agoda', name: '' },
      { code: 'agoda', name: 'Agoda', isActive: false },
      { code: 'agoda', name: 'Agoda', isMessaging: 'true' },
      { name: 'Agoda' },
    ]) {
      await http()
        .post('/platform/channels')
        .set(auth('QTHT'))
        .send(body)
        .expect(400);
    }
    expect(await channelAudit()).toEqual(before);
    expect(await channelRow('kynp')).toEqual({
      name: 'Kênh KYNP',
      is_active: true,
      has_external_code: false,
      is_messaging: false,
    });
  });

  it('database chặn đổi mã, đổi "có mã đơn", đổi "kênh nhắn tin", xoá kênh', async () => {
    await expect(
      pool.query("UPDATE channels SET code = 'kynp2' WHERE code = 'kynp'"),
    ).rejects.toThrow(/ma kenh khong doi duoc/);
    await expect(
      pool.query(
        "UPDATE channels SET has_external_code = true WHERE code = 'kynp'",
      ),
    ).rejects.toThrow(/chi dat luc tao/);
    // Đổi loại kênh làm đổi số đối soát của đơn cũ: chặn cả hai chiều.
    for (const [code, value] of [
      ['kynp', true],
      ['zalo', false],
    ] as const) {
      await expect(
        pool.query('UPDATE channels SET is_messaging = $2 WHERE code = $1', [
          code,
          value,
        ]),
      ).rejects.toMatchObject({ constraint: 'channels_messaging_immutable' });
    }
    expect((await channelRow('zalo')).is_messaging).toBe(true);
    await expect(
      pool.query("DELETE FROM channels WHERE code = 'kynp'"),
    ).rejects.toThrow(/khong xoa kenh/);
    await expect(
      pool.query("UPDATE channels SET is_active = false WHERE code = 'direct'"),
    ).rejects.toThrow(/luon bat/);
  });

  it('thêm kênh nhắn tin: lưu cờ, nhật ký có cờ; quầy thấy cờ ở danh sách kênh và đơn', async () => {
    const created = await http()
      .post('/platform/channels')
      .set(auth('QTHT'))
      .send({ code: 'tiktok', name: 'TikTok', isMessaging: true })
      .expect(201);
    expect(created.body).toEqual({
      code: 'tiktok',
      name: 'TikTok',
      hasExternalCode: false,
      isMessaging: true,
      isActive: true,
      system: false,
    });
    expect((await channelAudit()).at(-1)).toEqual({
      action: 'channel.created',
      actor_id: ids.QTHT,
      target_type: 'channel',
      target_id: 'tiktok',
      details: { name: 'TikTok', hasExternalCode: false, isMessaging: true },
    });
    const desk = (await http().get('/channels').set(auth('LT')).expect(200))
      .body as { code: string; isMessaging: boolean }[];
    expect(desk.find((c) => c.code === 'tiktok')).toMatchObject({
      isMessaging: true,
    });
    expect(desk.find((c) => c.code === 'zalo')).toMatchObject({
      isMessaging: true,
    });
    expect(desk.find((c) => c.code === 'traveloka')).toMatchObject({
      isMessaging: false,
    });
    const held = await hold('tiktok').expect(201);
    const bookingId = (held.body as { bookingId: string }).bookingId;
    const detail = await http()
      .get(`/bookings/${bookingId}`)
      .set(auth('LT'))
      .expect(200);
    expect(detail.body).toMatchObject({
      channelCode: 'tiktok',
      channelIsMessaging: true,
    });
  });

  it('nhân viên khách sạn (kể cả chủ) và người lạ bị 401, không ghi gì', async () => {
    const before = await channelAudit();
    for (const who of ['CHU', 'LT']) {
      await http().get('/platform/channels').set(auth(who)).expect(401);
      await http()
        .post('/platform/channels')
        .set(auth(who))
        .send({ code: 'agoda', name: 'Agoda' })
        .expect(401);
      await http()
        .patch('/platform/channels/kynp')
        .set(auth(who))
        .send({ isActive: false })
        .expect(401);
    }
    await http().get('/platform/channels').expect(401);
    await http()
      .patch('/platform/channels/kynp')
      .set({ Authorization: 'Bearer pa_khong-co-that' })
      .send({ isActive: false })
      .expect(401);
    expect(await channelAudit()).toEqual(before);
    expect((await channelRow('kynp')).is_active).toBe(true);
    expect(await channelRow('agoda')).toBeUndefined();
  });
});
