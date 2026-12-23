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
const URL = '/platform/hotels/KSA/channel-room-map';

interface MapRow {
  id: string;
  channelCode: string;
  channelName: string;
  externalName: string;
  roomTypeCode: string;
  roomTypeName: string;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
let typeB: string;
let adminId: string;
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const audit = async () =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, target_type, target_id, details
       FROM platform_audit_log WHERE action LIKE 'channel_room_map.%' ORDER BY id`,
    )
  ).rows;
const post = (body: object, url = URL) =>
  http().post(url).set(auth('QTHT')).send(body);
const g2j = (externalName: string, roomTypeCode = 'STANDARD') => ({
  channelCode: 'g2j',
  externalName,
  roomTypeCode,
});
const add = async (externalName: string, roomTypeCode?: string) =>
  (await post(g2j(externalName, roomTypeCode)).expect(201)).body as MapRow;

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const hotel = async (code: string) =>
    (
      await pool.query<{ id: string }>(
        'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
        [code],
      )
    ).rows[0].id;
  const roomType = async (hotelId: string, code: string, order: number) =>
    (
      await pool.query<{ id: string }>(
        `INSERT INTO room_types (hotel_id, code, name, sort_order)
         VALUES ($1, $2, initcap($2), $3) RETURNING id`,
        [hotelId, code, order],
      )
    ).rows[0].id;
  hotelA = await hotel('KSA');
  hotelB = await hotel('KSB');
  await roomType(hotelA, 'STANDARD', 1);
  await roomType(hotelA, 'VIP', 2);
  typeB = await roomType(hotelB, 'RIENG_B', 1);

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

  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, 'CHU', 'CHU', 'owner', $2, false)`,
    [hotelA, await hasher.hash(PASSWORD)],
  );
  tokens.CHU = (
    (
      await http()
        .post('/auth/login')
        .send({ hotelCode: 'KSA', staffCode: 'CHU', password: PASSWORD })
        .expect(200)
    ).body as { token: string }
  ).token;
  tokens.QTHT = (
    await app
      .get(PlatformAdminService)
      .grant({ code: 'QTHT', displayName: 'Quản trị' })
  ).token;
  adminId = (
    await pool.query<{ id: string }>(
      "SELECT id FROM platform_admins WHERE code = 'QTHT'",
    )
  ).rows[0].id;
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('map hạng phòng theo kênh', () => {
  it('khai, xem, đổi hạng, xoá; mỗi lần đổi thật ghi một dòng nhật ký', async () => {
    const empty = await http().get(URL).set(auth('QTHT')).expect(200);
    expect(empty.body).toEqual({
      hotelCode: 'KSA',
      hotelName: 'KSA',
      roomTypes: [
        { code: 'STANDARD', name: 'Standard' },
        { code: 'VIP', name: 'Vip' },
      ],
      maps: [],
    });

    const row = await add('  Phòng   Đôi ');
    expect(row).toEqual({
      id: expect.any(String),
      channelCode: 'g2j',
      channelName: 'G2J',
      externalName: 'Phòng Đôi',
      roomTypeCode: 'STANDARD',
      roomTypeName: 'Standard',
    });

    const patch = (roomTypeCode: string) =>
      http().patch(`${URL}/${row.id}`).set(auth('QTHT')).send({ roomTypeCode });
    const changed = await patch('VIP').expect(200);
    expect(changed.body).toEqual({
      ...row,
      roomTypeCode: 'VIP',
      roomTypeName: 'Vip',
    });
    // Gửi lại đúng hạng đang có: không ghi nhật ký.
    await patch('VIP').expect(200);
    await patch('KHONG_CO').expect(404);
    const list = await http().get(URL).set(auth('QTHT')).expect(200);
    expect((list.body as { maps: MapRow[] }).maps).toEqual([changed.body]);

    await http().delete(`${URL}/${row.id}`).set(auth('QTHT')).expect(200);
    await http().delete(`${URL}/${row.id}`).set(auth('QTHT')).expect(404);
    await patch('STANDARD').expect(404);

    const target = {
      actor_id: adminId,
      target_type: 'hotel',
      target_id: hotelA,
    };
    const name = { channelCode: 'g2j', externalName: 'Phòng Đôi' };
    expect(await audit()).toEqual([
      {
        action: 'channel_room_map.created',
        ...target,
        details: { ...name, roomTypeCode: 'STANDARD' },
      },
      {
        action: 'channel_room_map.updated',
        ...target,
        details: {
          ...name,
          roomTypeCodeFrom: 'STANDARD',
          roomTypeCodeTo: 'VIP',
        },
      },
      {
        action: 'channel_room_map.deleted',
        ...target,
        details: { ...name, roomTypeCode: 'VIP' },
      },
    ]);
  });

  it('một tên chỉ ra một hạng, kể cả khác hoa thường hay khai cùng lúc', async () => {
    await add('Phòng ĐƠN');
    const before = await audit();
    const taken = await post(g2j('phòng đơn', 'VIP')).expect(409);
    expect(taken.body).toMatchObject({ errorCode: 'room_name_taken' });
    expect(await audit()).toEqual(before);
    // Kênh khác dùng lại tên đó được.
    await post({ ...g2j('Phòng Đơn'), channelCode: 'ez_agoda' }).expect(201);

    const statuses = (
      await Promise.all(
        ['STANDARD', 'VIP', 'STANDARD', 'VIP'].map((type) =>
          post(g2j('Cùng lúc', type)),
        ),
      )
    ).map((response) => response.status);
    expect(statuses.sort((a, b) => a - b)).toEqual([201, 409, 409, 409]);
    expect((await audit()).length).toBe(before.length + 2);
  });

  it('không đụng được dữ liệu khách sạn khác', async () => {
    const row = await add('Của A');
    const before = await audit();
    const other = '/platform/hotels/KSB/channel-room-map';
    await post(g2j('Nhầm', 'RIENG_B')).expect(404);
    await http()
      .patch(`${other}/${row.id}`)
      .set(auth('QTHT'))
      .send({ roomTypeCode: 'RIENG_B' })
      .expect(404);
    await http().delete(`${other}/${row.id}`).set(auth('QTHT')).expect(404);
    const list = await http().get(other).set(auth('QTHT')).expect(200);
    expect((list.body as { maps: MapRow[] }).maps).toEqual([]);
    expect(await audit()).toEqual(before);
    // Database tự chặn, không chỉ code.
    await expect(
      pool.query(
        `INSERT INTO channel_room_map (hotel_id, channel_code, external_name, room_type_id)
         VALUES ($1, 'g2j', 'Sai', $2)`,
        [hotelA, typeB],
      ),
    ).rejects.toMatchObject({ constraint: 'channel_room_map_room_type_fkey' });
  });

  it('database từ chối tên chưa chuẩn hoá', async () => {
    for (const name of [
      '',
      ' a',
      'a  b',
      'a\tb',
      'Phòng'.normalize('NFD'),
      'a'.repeat(201),
    ]) {
      await expect(
        pool.query(
          `INSERT INTO channel_room_map (hotel_id, channel_code, external_name, room_type_id)
           VALUES ($1, 'g2j', $2, $3)`,
          [hotelB, name, typeB],
        ),
      ).rejects.toMatchObject({ constraint: 'channel_room_map_name_valid' });
    }
  });

  it('kênh, khách sạn không có thì 404; dữ liệu sai thì 400', async () => {
    const before = await audit();
    await post({ ...g2j('X'), channelCode: 'khong_co' }).expect(404);
    await post(g2j('X'), '/platform/hotels/KHONGCO/channel-room-map').expect(
      404,
    );
    await http()
      .get('/platform/hotels/KHONGCO/channel-room-map')
      .set(auth('QTHT'))
      .expect(404);
    await post(g2j('  ')).expect(400);
    await post({ ...g2j('X'), hotelId: hotelB }).expect(400);
    await http().delete(`${URL}/khong-phai-id`).set(auth('QTHT')).expect(400);
    expect(await audit()).toEqual(before);
  });

  it('chủ khách sạn và người lạ bị 401, không ghi gì', async () => {
    const row = await add('Giữ nguyên');
    const before = await audit();
    for (const headers of [auth('CHU'), {}]) {
      await http().get(URL).set(headers).expect(401);
      await http().post(URL).set(headers).send(g2j('Lạ')).expect(401);
      await http()
        .patch(`${URL}/${row.id}`)
        .set(headers)
        .send({ roomTypeCode: 'VIP' })
        .expect(401);
      await http().delete(`${URL}/${row.id}`).set(headers).expect(401);
    }
    expect(await audit()).toEqual(before);
  });
});
