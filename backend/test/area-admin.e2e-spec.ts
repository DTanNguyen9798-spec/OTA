import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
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
const platformAudit = async () =>
  (
    await pool.query<{
      action: string;
      actor_id: string | null;
      target_type: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_type, target_id, details
       FROM platform_audit_log ORDER BY id`,
    )
  ).rows;
const areaAuditOf = async () =>
  (await platformAudit()).filter((r) => r.action.startsWith('area.'));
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

  // Cấp quyền như lệnh `npm run platform:admin grant`.
  const platformAdmins = app.get(PlatformAdminService);
  for (const code of ['QTHT', 'QTHT2']) {
    tokens[code] = (
      await platformAdmins.grant({ code, displayName: `Quản trị ${code}` })
    ).token;
    ids[code] = (
      await pool.query<{ id: string }>(
        'SELECT id FROM platform_admins WHERE code = $1',
        [code],
      )
    ).rows[0].id;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('quản trị khu vực', () => {
  let q1: string;
  let q3: string;

  it('quản trị hệ thống tạo khu vực, ghi nhật ký hệ thống; chủ xem được danh sách', async () => {
    const created = await http()
      .post('/platform/areas')
      .set(auth('QTHT'))
      .send({ name: ' Quận  1 ', sortOrder: 2 })
      .expect(201);
    expect(created.body).toEqual({
      id: expect.any(String),
      name: 'Quận 1',
      sortOrder: 2,
      centerLat: null,
      centerLng: null,
    });
    q1 = (created.body as { id: string }).id;
    q3 = (
      (
        await http()
          .post('/platform/areas')
          .set(auth('QTHT2'))
          .send({ name: 'Quận 3' })
          .expect(201)
      ).body as { id: string }
    ).id;

    const expected = [
      {
        id: q3,
        name: 'Quận 3',
        sortOrder: 0,
        centerLat: null,
        centerLng: null,
      },
      {
        id: q1,
        name: 'Quận 1',
        sortOrder: 2,
        centerLat: null,
        centerLng: null,
      },
    ];
    for (const [path, who] of [
      ['/areas', 'CHU'],
      ['/areas', 'CHUB'],
      ['/platform/areas', 'QTHT'],
    ]) {
      expect((await http().get(path).set(auth(who)).expect(200)).body).toEqual(
        expected,
      );
    }
    expect(await areaAuditOf()).toEqual([
      {
        action: 'area.created',
        actor_id: ids.QTHT,
        target_type: 'area',
        target_id: q1,
        details: {
          name: 'Quận 1',
          sortOrder: 2,
          centerLat: null,
          centerLng: null,
        },
      },
      {
        action: 'area.created',
        actor_id: ids.QTHT2,
        target_type: 'area',
        target_id: q3,
        details: {
          name: 'Quận 3',
          sortOrder: 0,
          centerLat: null,
          centerLng: null,
        },
      },
    ]);
    // Dữ liệu chung: không ghi vào nhật ký khách sạn nào.
    expect(await auditOf(hotelA)).toEqual([]);
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('tên trùng (kể cả khác khoảng trắng) thì 409 area_name_taken, không ghi gì', async () => {
    const before = await platformAudit();
    const response = await http()
      .post('/platform/areas')
      .set(auth('QTHT'))
      .send({ name: 'Quận 1 ' })
      .expect(409);
    expect(response.body).toMatchObject({
      errorCode: 'area_name_taken',
      message: 'Tên khu vực đã có, hãy chọn tên khác',
    });
    const renamed = await http()
      .patch(`/platform/areas/${q3}`)
      .set(auth('QTHT'))
      .send({ name: 'Quận 1' })
      .expect(409);
    expect(renamed.body).toMatchObject({ errorCode: 'area_name_taken' });
    expect(await platformAudit()).toEqual(before);
    expect(
      (await pool.query('SELECT name FROM areas ORDER BY name')).rows,
    ).toEqual([{ name: 'Quận 1' }, { name: 'Quận 3' }]);
  });

  it('đổi tên và thứ tự, nhật ký ghi cũ và mới; gửi lại y hệt thì không ghi', async () => {
    const response = await http()
      .patch(`/platform/areas/${q1}`)
      .set(auth('QTHT'))
      .send({ name: 'Quận Một', sortOrder: 1 })
      .expect(200);
    expect(response.body).toEqual({
      id: q1,
      name: 'Quận Một',
      sortOrder: 1,
      centerLat: null,
      centerLng: null,
    });
    await http()
      .patch(`/platform/areas/${q1}`)
      .set(auth('QTHT'))
      .send({ sortOrder: 1 })
      .expect(200);
    const updates = (await areaAuditOf()).filter(
      (r) => r.action === 'area.updated',
    );
    expect(updates).toEqual([
      {
        action: 'area.updated',
        actor_id: ids.QTHT,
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
      .patch(`/platform/areas/${MISSING}`)
      .set(auth('QTHT'))
      .send({ name: 'X' })
      .expect(404);
    await http()
      .patch('/platform/areas/khong-phai-uuid')
      .set(auth('QTHT'))
      .send({ name: 'X' })
      .expect(400);
    for (const body of [
      {},
      { name: '' },
      { sortOrder: -1 },
      { name: 'X', id: q3 },
    ]) {
      await http()
        .patch(`/platform/areas/${q1}`)
        .set(auth('QTHT'))
        .send(body)
        .expect(400);
    }
    await http()
      .post('/platform/areas')
      .set(auth('QTHT'))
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
      await http().get('/hotel/area').set(auth(who)).expect(403);
      await http()
        .put('/hotel/area')
        .set(auth(who))
        .send({ areaId: q1 })
        .expect(403);
      await http().delete('/hotel/area').set(auth(who)).expect(403);
    }
    await http().get('/areas').expect(401);
    await http().put('/hotel/area').send({ areaId: q1 }).expect(401);
    await http().delete('/hotel/area').expect(401);
    expect(await auditOf(hotelA)).toEqual(before);
    expect(await hotelAreaOf(hotelA)).toBeNull();
  });

  it('chủ khách sạn (và mọi nhân viên) không tạo, sửa được khu vực', async () => {
    const before = await platformAudit();
    for (const who of ['CHU', 'CHUB', 'QL', 'LT', 'KT']) {
      // Route cũ đã bỏ.
      await http()
        .post('/areas')
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(404);
      await http()
        .patch(`/areas/${q1}`)
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(404);
      // Token khách sạn coi như không có trên route quản trị hệ thống.
      await http().get('/platform/areas').set(auth(who)).expect(401);
      await http()
        .post('/platform/areas')
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(401);
      await http()
        .patch(`/platform/areas/${q1}`)
        .set(auth(who))
        .send({ name: 'Quận 5' })
        .expect(401);
    }
    await http().get('/platform/areas').expect(401);
    await http().post('/platform/areas').send({ name: 'Quận 5' }).expect(401);
    await http()
      .post('/platform/areas')
      .set({ Authorization: 'Bearer pa_khong-co-that' })
      .send({ name: 'Quận 5' })
      .expect(401);
    expect(await platformAudit()).toEqual(before);
    expect((await pool.query('SELECT 1 FROM areas')).rowCount).toBe(2);
  });

  it('token quản trị hệ thống không dùng được cho route khách sạn', async () => {
    const before = await auditOf(hotelA);
    await http().get('/auth/me').set(auth('QTHT')).expect(401);
    await http().get('/areas').set(auth('QTHT')).expect(401);
    await http().get('/hotel/area').set(auth('QTHT')).expect(401);
    await http()
      .put('/hotel/area')
      .set(auth('QTHT'))
      .send({ areaId: q1 })
      .expect(401);
    await http().get('/staff').set(auth('QTHT')).expect(401);
    expect(await auditOf(hotelA)).toEqual(before);
    expect(await hotelAreaOf(hotelA)).toBeNull();
  });

  it('xoá khu vực: còn khách sạn gắn thì 409; gỡ xong thì xoá được, có nhật ký', async () => {
    const q7 = (
      (
        await http()
          .post('/platform/areas')
          .set(auth('QTHT'))
          .send({ name: 'Quận 7', sortOrder: 7 })
          .expect(201)
      ).body as { id: string }
    ).id;
    await http()
      .put('/hotel/area')
      .set(auth('CHUB'))
      .send({ areaId: q7 })
      .expect(200);

    const before = await platformAudit();
    const blocked = await http()
      .delete(`/platform/areas/${q7}`)
      .set(auth('QTHT'))
      .expect(409);
    expect(blocked.body).toMatchObject({
      errorCode: 'area_in_use',
      message:
        'Khu vực đang có 1 khách sạn gắn, hãy gỡ khu vực khỏi các khách sạn đó trước khi xoá',
    });
    expect(await platformAudit()).toEqual(before);
    expect(await hotelAreaOf(hotelB)).toBe(q7);

    // Nhân viên khách sạn (kể cả chủ) và người chưa đăng nhập không xoá được.
    for (const who of ['CHU', 'CHUB', 'QL', 'LT', 'KT']) {
      await http().delete(`/platform/areas/${q7}`).set(auth(who)).expect(401);
    }
    await http().delete(`/platform/areas/${q7}`).expect(401);
    await http()
      .delete(`/platform/areas/${MISSING}`)
      .set(auth('QTHT'))
      .expect(404);
    await http()
      .delete('/platform/areas/khong-phai-uuid')
      .set(auth('QTHT'))
      .expect(400);
    expect(await platformAudit()).toEqual(before);

    await http().delete('/hotel/area').set(auth('CHUB')).expect(200);
    const deleted = await http()
      .delete(`/platform/areas/${q7}`)
      .set(auth('QTHT2'))
      .expect(200);
    expect(deleted.body).toEqual({
      id: q7,
      name: 'Quận 7',
      sortOrder: 7,
      centerLat: null,
      centerLng: null,
    });
    expect(
      (await pool.query('SELECT 1 FROM areas WHERE id = $1', [q7])).rowCount,
    ).toBe(0);
    expect((await areaAuditOf()).at(-1)).toEqual({
      action: 'area.deleted',
      actor_id: ids.QTHT2,
      target_type: 'area',
      target_id: q7,
      details: {
        name: 'Quận 7',
        sortOrder: 7,
        centerLat: null,
        centerLng: null,
      },
    });
    await http().delete(`/platform/areas/${q7}`).set(auth('QTHT')).expect(404);
    await http()
      .put('/hotel/area')
      .set(auth('CHUB'))
      .send({ areaId: q7 })
      .expect(404);
  });

  it('toạ độ tâm: tạo, đổi tên vẫn giữ, gửi một nửa thì 400, null cả hai thì xoá', async () => {
    const send = (method: 'post' | 'patch', path: string, body: object) =>
      http()[method](path).set(auth('QTHT')).send(body);
    const created = await send('post', '/platform/areas', {
      name: 'Quận 10',
      centerLat: 10.7725,
      centerLng: 106.6678,
    }).expect(201);
    const { id } = created.body as { id: string };
    const center = { centerLat: 10.7725, centerLng: 106.6678 };
    expect(created.body).toMatchObject(center);

    const renamed = await send('patch', `/platform/areas/${id}`, {
      name: 'Quận 10 mới',
    }).expect(200);
    expect(renamed.body).toMatchObject(center);
    await send('patch', `/platform/areas/${id}`, { centerLat: 1 }).expect(400);

    const cleared = await send('patch', `/platform/areas/${id}`, {
      centerLat: null,
      centerLng: null,
    }).expect(200);
    expect(cleared.body).toMatchObject({ centerLat: null, centerLng: null });
  });
});

describe('cấp và thu hồi quyền quản trị hệ thống', () => {
  const admins = () => app.get(PlatformAdminService);
  const canList = (token: string) =>
    http()
      .get('/platform/areas')
      .set({ Authorization: `Bearer ${token}` });

  it('cấp lại thì token cũ hết hiệu lực; có nhật ký, không ghi token', async () => {
    const first = await admins().grant({ code: 'QTMOI', displayName: 'Mới' });
    expect(first.created).toBe(true);
    expect(first.token).toMatch(/^pa_[A-Za-z0-9_-]{43}$/);
    await canList(first.token).expect(200);

    const second = await admins().grant({ code: 'QTMOI', displayName: 'Mới' });
    expect(second.created).toBe(false);
    await canList(first.token).expect(401);
    await canList(second.token).expect(200);

    const id = (
      await pool.query<{ id: string }>(
        "SELECT id FROM platform_admins WHERE code = 'QTMOI'",
      )
    ).rows[0].id;
    const entries = (await platformAudit()).filter((r) => r.target_id === id);
    expect(entries).toEqual([
      {
        action: 'platform_admin.granted',
        actor_id: null,
        target_type: 'platform_admin',
        target_id: id,
        details: { source: 'server_command', created: true },
      },
      {
        action: 'platform_admin.granted',
        actor_id: null,
        target_type: 'platform_admin',
        target_id: id,
        details: {
          source: 'server_command',
          created: false,
          sessionsRevoked: 1,
        },
      },
    ]);
    expect(JSON.stringify(entries)).not.toContain(second.token);
  });

  it('thu hồi thì mọi phiên 401; cấp lại thì bật lại', async () => {
    const { token } = await admins().grant({
      code: 'QTTHU',
      displayName: 'Thử',
    });
    await canList(token).expect(200);
    await expect(admins().revoke('QTTHU')).resolves.toEqual({
      sessionsRevoked: 1,
    });
    await canList(token).expect(401);
    const again = await admins().grant({ code: 'QTTHU', displayName: 'Thử' });
    await canList(again.token).expect(200);
    await expect(admins().revoke('KHONGCO')).rejects.toThrow(
      'Không có quản trị hệ thống mang mã này',
    );
  });

  it('phiên hết hạn thì 401', async () => {
    const { token } = await admins().grant({
      code: 'QTHETHAN',
      displayName: 'Hết hạn',
    });
    await pool.query(
      `UPDATE platform_admin_sessions SET expires_at = now() - interval '1 second'
       WHERE admin_id = (SELECT id FROM platform_admins WHERE code = 'QTHETHAN')`,
    );
    await canList(token).expect(401);
  });

  it('nhật ký hệ thống chỉ thêm, không sửa xoá được', async () => {
    await expect(pool.query('DELETE FROM platform_audit_log')).rejects.toThrow(
      /chi duoc them/,
    );
    await expect(
      pool.query("UPDATE platform_audit_log SET action = 'x.y'"),
    ).rejects.toThrow(/chi duoc them/);
  });
});

describe('toạ độ khách sạn', () => {
  const put = (who: string, code: string, body: object) =>
    http().put(`/platform/hotels/${code}/location`).set(auth(who)).send(body);
  const locationAudit = async () =>
    (await platformAudit()).filter(
      (r) => r.action === 'hotel.location_updated',
    );

  it('quản trị hệ thống xem, đặt, xoá; ghi nhật ký một lần', async () => {
    const list = await http()
      .get('/platform/hotels')
      .set(auth('QTHT'))
      .expect(200);
    expect(list.body).toMatchObject([
      { code: 'KSA', name: 'A', lat: null, lng: null },
      { code: 'KSB', name: 'B', lat: null, lng: null },
    ]);
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO areas (name, sort_order, center_lat, center_lng)
       VALUES ('Khu thử toạ độ', 9, 10.7725, 106.6678) RETURNING id`,
    );
    await pool.query('UPDATE hotels SET area_id = $1 WHERE id = $2', [
      rows[0].id,
      hotelB,
    ]);
    const spot = { lat: 10.7825, lng: 106.6678 };
    const saved = await put('QTHT', 'KSB', spot).expect(200);
    expect(saved.body).toEqual({
      code: 'KSB',
      name: 'B',
      areaName: 'Khu thử toạ độ',
      address: null,
      phone: null,
      ...spot,
    });
    // Gửi lại đúng số cũ thì không ghi thêm.
    await put('QTHT', 'KSB', spot).expect(200);
    expect(await locationAudit()).toEqual([
      {
        action: 'hotel.location_updated',
        actor_id: ids.QTHT,
        target_type: 'hotel',
        target_id: hotelB,
        details: {
          latFrom: null,
          latTo: spot.lat,
          lngFrom: null,
          lngTo: spot.lng,
        },
      },
    ]);
    const { rows: stored } = await pool.query(
      'SELECT lat, lng FROM hotels ORDER BY code',
    );
    expect(stored).toEqual([{ lat: null, lng: null }, spot]);
    const none = { lat: null, lng: null };
    const cleared = await put('QTHT', 'KSB', none).expect(200);
    expect(cleared.body).toMatchObject(none);
    expect((await locationAudit()).map((r) => r.details)).toContainEqual({
      latFrom: spot.lat,
      latTo: null,
      lngFrom: spot.lng,
      lngTo: null,
    });
  });

  it('không gửi toạ độ thì giữ toạ độ người khác vừa đặt', async () => {
    const spot = { lat: 10.1, lng: 106.1 };
    await put('QTHT', 'KSA', spot).expect(200);
    const saved = await put('QTHT', 'KSA', { address: '1 Đường Thử' }).expect(
      200,
    );
    expect(saved.body).toMatchObject({ ...spot, address: '1 Đường Thử' });
    const { rows } = await pool.query(
      "SELECT lat, lng FROM hotels WHERE code = 'KSA'",
    );
    expect(rows).toEqual([spot]);
    await put('QTHT', 'KSA', { lat: 10.1 }).expect(400);
    // Trả lại như cũ cho các bài sau.
    await put('QTHT', 'KSA', { lat: null, lng: null, address: null }).expect(
      200,
    );
  });

  it('nhập, sửa, xoá địa chỉ; không gửi thì giữ nguyên; nhật ký ghi cũ và mới', async () => {
    const none = { lat: null, lng: null };
    const typed = '  12 Đường Mẫu, Quận 1  ';
    const saved = await put('QTHT', 'KSA', { ...none, address: typed }).expect(
      200,
    );
    expect(saved.body).toMatchObject({ address: '12 Đường Mẫu, Quận 1' });
    expect((await locationAudit()).map((r) => r.details)).toContainEqual({
      latFrom: null,
      latTo: null,
      lngFrom: null,
      lngTo: null,
      addressFrom: null,
      addressTo: '12 Đường Mẫu, Quận 1',
    });
    const count = (await locationAudit()).length;
    // Bản web cũ chỉ gửi toạ độ: địa chỉ còn nguyên, không ghi thêm.
    const kept = await put('QTHT', 'KSA', none).expect(200);
    expect(kept.body).toMatchObject({ address: '12 Đường Mẫu, Quận 1' });
    expect(await locationAudit()).toHaveLength(count);
    for (const address of ['x'.repeat(301), 'dòng một\ndòng hai', 5]) {
      await put('QTHT', 'KSA', { ...none, address }).expect(400);
    }
    const cleared = await put('QTHT', 'KSA', { ...none, address: ' ' }).expect(
      200,
    );
    expect(cleared.body).toMatchObject({ address: null });
    await expect(
      pool.query("UPDATE hotels SET address = repeat('x', 301)"),
    ).rejects.toThrow('hotels_address_length');
  });

  it('nhập, xoá số điện thoại: lưu chỉ chữ số; web cũ sửa địa chỉ không làm mất số', async () => {
    const phone = '02838221234';
    const saved = await put('QTHT', 'KSA', { phone: '(028) 3822 1234' });
    expect(saved.status).toBe(200);
    expect(saved.body).toMatchObject({ phone, address: null });
    expect((await locationAudit()).map((r) => r.details)).toContainEqual({
      latFrom: null,
      latTo: null,
      lngFrom: null,
      lngTo: null,
      phoneFrom: null,
      phoneTo: phone,
    });
    const count = (await locationAudit()).length;
    // Cùng số, khác cách viết: không ghi thêm.
    await put('QTHT', 'KSA', { phone: '+84 28 3822 1234' }).expect(200);
    expect(await locationAudit()).toHaveLength(count);
    // Bản web cũ chỉ biết toạ độ và địa chỉ.
    const old = { lat: null, lng: null, address: '1 Đường Thử' };
    const kept = await put('QTHT', 'KSA', old).expect(200);
    expect(kept.body).toMatchObject({ phone, address: '1 Đường Thử' });
    const list = await http().get('/platform/hotels').set(auth('QTHT'));
    expect(list.body).toMatchObject([
      { code: 'KSA', phone },
      { code: 'KSB', phone: null },
    ]);

    await put('QTHT', 'KSA', { phone: '12345' }).expect(400);
    const cleared = await put('QTHT', 'KSA', { phone: '', address: '' });
    expect(cleared.body).toMatchObject({ phone: null, address: null });
    for (const bad of ['028 3822 1234', '+842838221234', '0901234567\n', '']) {
      await expect(
        pool.query("UPDATE hotels SET phone = $1 WHERE code = 'KSA'", [bad]),
      ).rejects.toThrow('hotels_phone_format');
    }
  });

  it('nhân viên khách sạn, kể cả chủ: 401; sai cặp, ngoài khoảng: 400; không có: 404', async () => {
    const spot = { lat: 10, lng: 106 };
    await http().get('/platform/hotels').expect(401);
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      await http().get('/platform/hotels').set(auth(who)).expect(401);
      await put(who, 'KSA', spot).expect(401);
    }
    for (const body of [
      { lat: 10 },
      { lat: 10, lng: null },
      { lat: 91, lng: 106 },
      { lat: 10, lng: 181 },
      { lat: '10', lng: 106 },
      { ...spot, name: 'x' },
    ]) {
      await put('QTHT', 'KSA', body).expect(400);
    }
    await put('QTHT', 'KHONGCO', spot).expect(404);
  });
});
