import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const MISSING = '00000000-0000-4000-8000-000000000000';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const auditOf = async (hotelId: string) =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_type: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_type, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND (action LIKE 'area.%' OR action LIKE 'hotel.area_%')
       ORDER BY id`,
      [hotelId],
    )
  ).rows;
const hotelAreaOf = async (hotelId: string) =>
  (
    await pool.query<{ area_id: string | null }>(
      'SELECT area_id FROM hotels WHERE id = $1',
      [hotelId],
    )
  ).rows[0].area_id;

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);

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

  const staff: [string, string, string, StaffRole][] = [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['CHUB', hotelB, 'KSB', 'owner'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    ids[code] = added[0].id;
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('quản trị khu vực', () => {
  let q1: string;
  let q3: string;

  it('chủ tạo khu vực, có nhật ký; danh sách theo thứ tự', async () => {
    const created = await http()
      .post('/areas')
      .set(auth('CHU'))
      .send({ name: ' Quận  1 ', sortOrder: 2 })
      .expect(201);
    expect(created.body).toEqual({
      id: expect.any(String),
      name: 'Quận 1',
      sortOrder: 2,
    });
    q1 = (created.body as { id: string }).id;
    q3 = (
      (
        await http()
          .post('/areas')
          .set(auth('CHUB'))
          .send({ name: 'Quận 3' })
          .expect(201)
      ).body as { id: string }
    ).id;

    const list = await http().get('/areas').set(auth('CHU')).expect(200);
    expect(list.body).toEqual([
      { id: q3, name: 'Quận 3', sortOrder: 0 },
      { id: q1, name: 'Quận 1', sortOrder: 2 },
    ]);
    expect(await auditOf(hotelA)).toEqual([
      {
        action: 'area.created',
        actor_id: ids.CHU,
        target_type: 'area',
        target_id: q1,
        details: { name: 'Quận 1', sortOrder: 2 },
      },
    ]);
  });

  it('tên trùng (kể cả khác khoảng trắng) thì 409 area_name_taken, không ghi gì', async () => {
    const before = await auditOf(hotelA);
    const response = await http()
      .post('/areas')
      .set(auth('CHU'))
      .send({ name: 'Quận 1 ' })
      .expect(409);
    expect(response.body).toMatchObject({
      errorCode: 'area_name_taken',
      message: 'Tên khu vực đã có, hãy chọn tên khác',
    });
    const renamed = await http()
      .patch(`/areas/${q3}`)
      .set(auth('CHU'))
      .send({ name: 'Quận 1' })
      .expect(409);
    expect(renamed.body).toMatchObject({ errorCode: 'area_name_taken' });
    expect(await auditOf(hotelA)).toEqual(before);
    expect(
      (await pool.query('SELECT name FROM areas ORDER BY name')).rows,
    ).toEqual([{ name: 'Quận 1' }, { name: 'Quận 3' }]);
  });

  it('đổi tên và thứ tự, nhật ký ghi cũ và mới; gửi lại y hệt thì không ghi', async () => {
    const response = await http()
      .patch(`/areas/${q1}`)
      .set(auth('CHU'))
      .send({ name: 'Quận Một', sortOrder: 1 })
      .expect(200);
    expect(response.body).toEqual({ id: q1, name: 'Quận Một', sortOrder: 1 });
    await http()
      .patch(`/areas/${q1}`)
      .set(auth('CHU'))
      .send({ sortOrder: 1 })
      .expect(200);
    const updates = (await auditOf(hotelA)).filter(
      (r) => r.action === 'area.updated',
    );
    expect(updates).toEqual([
      {
        action: 'area.updated',
        actor_id: ids.CHU,
        target_type: 'area',
        target_id: q1,
        details: {
          nameFrom: 'Quận 1',
          nameTo: 'Quận Một',
          sortOrderFrom: 2,
          sortOrderTo: 1,
        },
      },
    ]);
  });

  it('khu vực không có thì 404, dữ liệu sai thì 400', async () => {
    await http()
      .patch(`/areas/${MISSING}`)
      .set(auth('CHU'))
      .send({ name: 'X' })
      .expect(404);
    await http()
      .patch('/areas/khong-phai-uuid')
      .set(auth('CHU'))
      .send({ name: 'X' })
      .expect(400);
    for (const body of [
      {},
      { name: '' },
      { sortOrder: -1 },
      { name: 'X', id: q3 },
    ]) {
      await http()
        .patch(`/areas/${q1}`)
        .set(auth('CHU'))
        .send(body)
        .expect(400);
    }
    await http()
      .post('/areas')
      .set(auth('CHU'))
      .send({ name: '  ' })
      .expect(400);
  });

  it('gán và gỡ khu vực cho khách sạn của mình, có nhật ký', async () => {
    expect(
      (await http().get('/hotel/area').set(auth('CHU')).expect(200)).body,
    ).toEqual({ areaId: null, areaName: null });

    const assigned = await http()
      .put('/hotel/area')
      .set(auth('CHU'))
      .send({ areaId: q1.toUpperCase() })
      .expect(200);
    expect(assigned.body).toEqual({ areaId: q1, areaName: 'Quận Một' });
    expect(await hotelAreaOf(hotelA)).toBe(q1);
    expect(await hotelAreaOf(hotelB)).toBeNull();

    await http()
      .put('/hotel/area')
      .set(auth('CHU'))
      .send({ areaId: q3 })
      .expect(200);
    await http()
      .put('/hotel/area')
      .set(auth('CHU'))
      .send({ areaId: q3 })
      .expect(200);
    const unassigned = await http()
      .delete('/hotel/area')
      .set(auth('CHU'))
      .expect(200);
    expect(unassigned.body).toEqual({ areaId: null, areaName: null });
    expect(await hotelAreaOf(hotelA)).toBeNull();
    await http().delete('/hotel/area').set(auth('CHU')).expect(200);

    const changes = (await auditOf(hotelA)).filter((r) =>
      r.action.startsWith('hotel.'),
    );
    expect(changes).toEqual([
      {
        action: 'hotel.area_assigned',
        actor_id: ids.CHU,
        target_type: 'hotel',
        target_id: hotelA,
        details: { areaIdFrom: null, areaIdTo: q1 },
      },
      {
        action: 'hotel.area_assigned',
        actor_id: ids.CHU,
        target_type: 'hotel',
        target_id: hotelA,
        details: { areaIdFrom: q1, areaIdTo: q3 },
      },
      {
        action: 'hotel.area_unassigned',
        actor_id: ids.CHU,
        target_type: 'hotel',
        target_id: hotelA,
        details: { areaIdFrom: q3, areaIdTo: null },
      },
    ]);
  });

  it('gán khu vực không có thì 404; không gán hộ khách sạn khác được', async () => {
    await http()
      .put('/hotel/area')
      .set(auth('CHU'))
      .send({ areaId: MISSING })
      .expect(404);
    await http()
      .put('/hotel/area')
      .set(auth('CHU'))
      .send({ areaId: q1, hotelId: hotelB })
      .expect(400);
    expect(await hotelAreaOf(hotelA)).toBeNull();
    expect(await hotelAreaOf(hotelB)).toBeNull();
  });

  it('quản lý, lễ tân, kế toán bị từ chối 403; chưa đăng nhập 401; không ghi gì', async () => {
    const before = await auditOf(hotelA);
    for (const who of ['QL', 'LT', 'KT']) {
      await http().get('/areas').set(auth(who)).expect(403);
      await http()
        .post('/areas')
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(403);
      await http()
        .patch(`/areas/${q1}`)
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(403);
      await http().get('/hotel/area').set(auth(who)).expect(403);
      await http()
        .put('/hotel/area')
        .set(auth(who))
        .send({ areaId: q1 })
        .expect(403);
      await http().delete('/hotel/area').set(auth(who)).expect(403);
    }
    await http().get('/areas').expect(401);
    await http().post('/areas').send({ name: 'Quận 5' }).expect(401);
    await http().put('/hotel/area').send({ areaId: q1 }).expect(401);
    await http().delete('/hotel/area').expect(401);
    expect(await auditOf(hotelA)).toEqual(before);
    expect(await hotelAreaOf(hotelA)).toBeNull();
    expect((await pool.query('SELECT 1 FROM areas')).rowCount).toBe(2);
  });
});
