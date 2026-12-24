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
const URL = '/platform/channel-senders';

interface SenderRow {
  id: string;
  channelCode: string;
  channelName: string;
  address: string;
  dkimDomain: string;
  isActive: boolean;
  createdAt: string;
  updatedAt: string;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let adminId: string;
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const audit = async () =>
  (
    await pool.query<{ action: string; actor_id: string; details: object }>(
      `SELECT action, actor_id, target_type, target_id, details
       FROM platform_audit_log WHERE action LIKE 'channel_sender.%' ORDER BY id`,
    )
  ).rows;
const sender = (address: string, channelCode = 'g2j') => ({
  channelCode,
  address,
  dkimDomain: 'kenh.example',
});
const post = (body: object) => http().post(URL).set(auth('QTHT')).send(body);
const patch = (id: string, body: object) =>
  http().patch(`${URL}/${id}`).set(auth('QTHT')).send(body);
const list = async () =>
  (await http().get(URL).set(auth('QTHT')).expect(200)).body as SenderRow[];

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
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
    `WITH h AS (INSERT INTO hotels (name, code) VALUES ('KSA', 'KSA') RETURNING id)
     INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT id, 'CHU', 'CHU', 'owner', $1, false FROM h`,
    [await hasher.hash(PASSWORD)],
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

describe('khai người gửi của kênh', () => {
  it('khai, xem, đổi tên miền, tắt; mỗi lần đổi thật ghi một dòng nhật ký', async () => {
    expect(await list()).toEqual([]);
    const row = (
      await post({
        channelCode: 'g2j',
        address: ' Booking@Kenh.example ',
        dkimDomain: 'KENH.example',
      }).expect(201)
    ).body as SenderRow;
    expect(row).toEqual({
      id: expect.any(String),
      channelCode: 'g2j',
      channelName: 'G2J',
      address: 'booking@kenh.example',
      dkimDomain: 'kenh.example',
      isActive: true,
      createdAt: expect.any(String),
      updatedAt: expect.any(String),
    });

    const changed = (
      await patch(row.id, { dkimDomain: 'mail.kenh.example' }).expect(200)
    ).body as SenderRow;
    expect(changed).toEqual({
      ...row,
      dkimDomain: 'mail.kenh.example',
      updatedAt: expect.any(String),
    });
    const off = (await patch(row.id, { isActive: false }).expect(200))
      .body as SenderRow;
    expect(off.isActive).toBe(false);
    // Gửi lại đúng giá trị đang có: không ghi gì.
    const again = await patch(row.id, {
      isActive: false,
      dkimDomain: 'mail.kenh.example',
    }).expect(200);
    expect(again.body).toEqual(off);
    expect(await list()).toEqual([off]);

    const target = {
      actor_id: adminId,
      target_type: 'channel',
      target_id: 'g2j',
    };
    const address = 'booking@kenh.example';
    expect(await audit()).toEqual([
      {
        action: 'channel_sender.created',
        ...target,
        details: { address, dkimDomain: 'kenh.example' },
      },
      {
        action: 'channel_sender.updated',
        ...target,
        details: {
          address,
          dkimDomainFrom: 'kenh.example',
          dkimDomainTo: 'mail.kenh.example',
        },
      },
      {
        action: 'channel_sender.updated',
        ...target,
        details: { address, isActiveFrom: true, isActiveTo: false },
      },
    ]);
  });

  it('một địa chỉ khai một lần cho mỗi kênh, kể cả khai cùng lúc', async () => {
    const before = await audit();
    const statuses = (
      await Promise.all(
        ['trung@kenh.example', 'TRUNG@kenh.example', 'Trung@KENH.example'].map(
          (address) => post(sender(address)),
        ),
      )
    ).map((response) => response.status);
    expect(statuses.sort((a, b) => a - b)).toEqual([201, 409, 409]);
    const taken = await post(sender('trung@kenh.example')).expect(409);
    expect(taken.body).toMatchObject({ errorCode: 'sender_taken' });
    // Bên trung gian gửi cho nhiều kênh từ một địa chỉ.
    await post(sender('trung@kenh.example', 'ez_agoda')).expect(201);
    expect((await audit()).length).toBe(before.length + 2);
  });

  it('kênh hay dòng không có thì 404; dữ liệu sai thì 400; không có xoá', async () => {
    const row = (await post(sender('sai@kenh.example')).expect(201))
      .body as SenderRow;
    const before = await audit();
    await post(sender('x@kenh.example', 'khong_co')).expect(404);
    await patch('00000000-0000-4000-8000-000000000000', {
      isActive: false,
    }).expect(404);
    for (const code of ['direct', 'walk_in']) {
      await post(sender('x@kenh.example', code)).expect(400);
    }
    await post(sender('khong-phai-email')).expect(400);
    await post({ ...sender('x@kenh.example'), hotelCode: 'KSA' }).expect(400);
    await patch(row.id, {}).expect(400);
    await patch(row.id, { address: 'khac@kenh.example' }).expect(400);
    await patch('khong-phai-id', { isActive: false }).expect(400);
    await http().delete(`${URL}/${row.id}`).set(auth('QTHT')).expect(404);
    expect(await audit()).toEqual(before);
  });

  it('dòng cũ của kênh app Khách, tại quầy: chỉ tắt được', async () => {
    for (const code of ['direct', 'walk_in']) {
      const { id } = (
        await pool.query<{ id: string }>(
          `INSERT INTO channel_senders (channel_code, address, dkim_domain)
           VALUES ($1, 'cu@kenh.example', 'kenh.example') RETURNING id`,
          [code],
        )
      ).rows[0];
      await patch(id, { dkimDomain: 'khac.example' }).expect(400);
      await patch(id, { isActive: false }).expect(200);
      const before = await audit();
      await patch(id, { isActive: true }).expect(400);
      expect(await audit()).toEqual(before);
      expect((await list()).find((s) => s.id === id)).toMatchObject({
        isActive: false,
        dkimDomain: 'kenh.example',
      });
    }
  });

  it('database từ chối địa chỉ, tên miền chưa chuẩn hoá', async () => {
    const insert = (address: string, domain: string) =>
      pool.query(
        `INSERT INTO channel_senders (channel_code, address, dkim_domain)
         VALUES ('g2j', $1, $2)`,
        [address, domain],
      );
    for (const address of [
      '',
      'A@kenh.example',
      ' a@kenh.example',
      '@kenh.example',
      'a@kenh',
      'a@kenh.example\n',
    ]) {
      await expect(insert(address, 'kenh.example')).rejects.toMatchObject({
        constraint: 'channel_senders_address_valid',
      });
    }
    for (const domain of ['', 'com', 'KENH.example', '*.kenh.example']) {
      await expect(insert('db@kenh.example', domain)).rejects.toMatchObject({
        constraint: 'channel_senders_dkim_domain_valid',
      });
    }
  });

  it('chủ khách sạn và người lạ bị 401, không ghi gì', async () => {
    const row = (await post(sender('giu@kenh.example')).expect(201))
      .body as SenderRow;
    const before = await audit();
    for (const headers of [auth('CHU'), {}]) {
      await http().get(URL).set(headers).expect(401);
      await http()
        .post(URL)
        .set(headers)
        .send(sender('la@kenh.example'))
        .expect(401);
      await http()
        .patch(`${URL}/${row.id}`)
        .set(headers)
        .send({ isActive: false })
        .expect(401);
    }
    expect(await audit()).toEqual(before);
    expect((await list()).find((s) => s.id === row.id)).toEqual(row);
  });
});
