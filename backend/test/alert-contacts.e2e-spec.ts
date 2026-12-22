import { randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { rekeyAlertContacts } from '../src/alert/alert-contact-rekey.js';
import { alertContactContext } from '../src/alert/alert-contact.service.js';
import { FIELD_KEYS_ENV, FieldCrypto } from '../src/crypto/field-crypto.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
// Khoá chỉ sống trong test này.
const KEYS = `1:${randomBytes(32).toString('base64')}`;
const PHONE = '090 123 4567';
const PHONE_DIGITS = '901234567';
const PHONE_2 = '0912 223 333';
const PHONE_3 = '0987 654 321';

interface ContactBody {
  id: string;
  label: string;
  last3: string;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
const tokens: Record<string, string> = {};

async function createApp(keys: string | undefined) {
  if (keys === undefined) delete process.env[FIELD_KEYS_ENV];
  else process.env[FIELD_KEYS_ENV] = keys;
  const { AppModule } = await import('../src/app.module.js');
  const created = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(new PasswordHasher({ logN: 10 }))
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await created.init();
  return created;
}

const call = (
  token: string,
  method: 'get' | 'post' | 'delete',
  path: string,
  body?: object,
  target = app,
) =>
  request(target.getHttpServer())
    [method](path)
    .set('Authorization', `Bearer ${token}`)
    .send(body);

const add = (token: string, label = 'Quầy', phone = PHONE, target = app) =>
  call(token, 'post', '/alert-contacts', { label, phone }, target);

const auditOf = async (id: string) =>
  (
    await pool.query<{ action: string; details: object }>(
      'SELECT action, details FROM audit_log WHERE target_id = $1 ORDER BY id',
      [id],
    )
  ).rows;

async function clearContacts() {
  await pool.query('DELETE FROM alert_contacts');
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hash = await new PasswordHasher({ logN: 10 }).hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  hotelA = rows[0].id;
  const people: [string, string, string, StaffRole][] = [
    ['A_CHU', rows[0].id, 'CHU', 'owner'],
    ['A_QL', rows[0].id, 'QL', 'manager'],
    ['A_LT', rows[0].id, 'LT', 'receptionist'],
    ['A_KT', rows[0].id, 'KT', 'accountant'],
    ['B_CHU', rows[1].id, 'CHU', 'owner'],
  ];
  for (const [, hotelId, code, role] of people) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, hash],
    );
  }
  app = await createApp(KEYS);
  for (const [name, , code] of people) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({
        hotelCode: name.slice(0, 1) === 'A' ? 'KSA' : 'KSB',
        staffCode: code,
        password: PASSWORD,
      })
      .expect(200);
    tokens[name] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(clearContacts);

describe('quyen', () => {
  it.each(['A_LT', 'A_KT'])('%s khong xem, them, xoa duoc', async (who) => {
    await call(tokens[who], 'get', '/alert-contacts').expect(403);
    await add(tokens[who]).expect(403);
    await call(tokens[who], 'delete', `/alert-contacts/${UNKNOWN}`).expect(403);
  });

  it('chua dang nhap thi 401', async () => {
    await request(app.getHttpServer()).get('/alert-contacts').expect(401);
  });

  it.each(['A_CHU', 'A_QL'])('%s them va xoa duoc', async (who) => {
    const created = await add(tokens[who]).expect(201);
    const { id } = created.body as ContactBody;
    await call(tokens[who], 'delete', `/alert-contacts/${id}`).expect(204);
  });
});

describe('them so', () => {
  it('chi tra 3 so cuoi, database chi giu ban ma', async () => {
    const response = await add(tokens.A_CHU).expect(201);
    const body = response.body as ContactBody;
    expect(body).toMatchObject({ label: 'Quầy', last3: '567' });
    expect(JSON.stringify(body)).not.toContain(PHONE_DIGITS);

    const { rows } = await pool.query<{
      phone_encrypted: string;
      phone_last3: string;
    }>(
      'SELECT phone_encrypted, phone_last3 FROM alert_contacts WHERE id = $1',
      [body.id],
    );
    expect(rows[0].phone_last3).toBe('567');
    expect(rows[0].phone_encrypted).toMatch(/^v1\./);
    expect(rows[0].phone_encrypted).not.toContain(PHONE_DIGITS);
    // Giải mã được bằng đúng khoá và đúng dòng; số đã chuẩn hoá.
    const crypto = new FieldCrypto(KEYS);
    expect(
      crypto.decrypt(
        rows[0].phone_encrypted,
        alertContactContext(hotelA, body.id),
      ),
    ).toBe('+84901234567');
    expect(() =>
      crypto.decrypt(
        rows[0].phone_encrypted,
        alertContactContext(hotelA, UNKNOWN),
      ),
    ).toThrow();

    const list = await call(tokens.A_QL, 'get', '/alert-contacts').expect(200);
    expect(list.body).toEqual({
      contacts: [expect.objectContaining({ id: body.id, last3: '567' })],
      maxContacts: 2,
      encryptionAvailable: true,
    });
    expect(JSON.stringify(list.body)).not.toContain(PHONE_DIGITS);
  });

  it('nhat ky khong ghi so', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    const entries = await auditOf((body as ContactBody).id);
    expect(entries.map((e) => e.action)).toEqual(['alert_contact.created']);
    expect(entries[0].details).toEqual({ label: 'Quầy' });
  });

  it('so sai thi 400, khong nhac lai so', async () => {
    const response = await add(tokens.A_CHU, 'Quầy', '028 3812 3456').expect(
      400,
    );
    expect(JSON.stringify(response.body)).not.toContain('3812');
    await add(tokens.A_CHU, 'Quầy 0901234567').expect(400);
    await call(tokens.A_CHU, 'post', '/alert-contacts', {
      label: 'Quầy',
      phone: PHONE,
      isActive: false,
    }).expect(400);
  });

  it('toi da 2 so dang dung', async () => {
    await add(tokens.A_CHU, 'Quầy').expect(201);
    await add(tokens.A_QL, 'Quản lý', PHONE_2).expect(201);
    const third = await add(tokens.A_CHU, 'Thêm', PHONE_3).expect(409);
    expect(third.body).toMatchObject({ errorCode: 'alert_contact_limit' });
  });

  it('nhieu nguoi them cung luc van khong vuot 2 so', async () => {
    const results = await Promise.all(
      Array.from({ length: 6 }, (_, i) =>
        add(i % 2 ? tokens.A_CHU : tokens.A_QL, `So ${i}`, `090100000${i}`),
      ),
    );
    expect(results.map((r) => r.status).sort((x, y) => x - y)).toEqual([
      201, 201, 409, 409, 409, 409,
    ]);
    const { rows } = await pool.query(
      'SELECT 1 FROM alert_contacts WHERE hotel_id = $1 AND is_active',
      [hotelA],
    );
    expect(rows).toHaveLength(2);
  });

  it('khach san khac khong thay, khong xoa duoc', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    const list = await call(tokens.B_CHU, 'get', '/alert-contacts').expect(200);
    expect((list.body as { contacts: unknown[] }).contacts).toEqual([]);
    await call(
      tokens.B_CHU,
      'delete',
      `/alert-contacts/${(body as ContactBody).id}`,
    ).expect(404);
    // Khách sạn B vẫn có 2 chỗ riêng, và được dùng cùng số với khách sạn A.
    await add(tokens.B_CHU).expect(201);
    await add(tokens.B_CHU, 'Quầy', PHONE_2).expect(201);
  });
});

describe('trung so', () => {
  it('cung so du go khac kieu thi 409, khong nhac lai so, khong ghi nhat ky', async () => {
    await add(tokens.A_CHU, 'Quầy').expect(201);
    const audited = async () =>
      (
        await pool.query('SELECT 1 FROM audit_log WHERE hotel_id = $1', [
          hotelA,
        ])
      ).rowCount;
    const before = await audited();
    for (const phone of ['+84901234567', '0901234567', '84 90.123.4567']) {
      const response = await add(tokens.A_QL, 'Quản lý', phone).expect(409);
      expect(response.body).toMatchObject({
        errorCode: 'alert_contact_duplicate',
      });
      const text = JSON.stringify(response.body);
      expect(text).not.toContain(PHONE_DIGITS);
      expect(text).not.toContain('567');
    }
    const { rows } = await pool.query(
      `SELECT 1 FROM alert_contacts WHERE hotel_id = $1`,
      [hotelA],
    );
    expect(rows).toHaveLength(1);
    expect(await audited()).toBe(before);
  });

  it('dang du 2 so thi bao trung truoc gioi han', async () => {
    await add(tokens.A_CHU, 'Quầy').expect(201);
    await add(tokens.A_CHU, 'Quản lý', PHONE_2).expect(201);
    const again = await add(tokens.A_CHU, 'Lại', PHONE_2).expect(409);
    expect(again.body).toMatchObject({ errorCode: 'alert_contact_duplicate' });
  });

  it('nhieu nguoi them cung mot so cung luc chi luu mot lan', async () => {
    const results = await Promise.all(
      Array.from({ length: 4 }, (_, i) =>
        add(i % 2 ? tokens.A_CHU : tokens.A_QL, `So ${i}`),
      ),
    );
    expect(results.map((r) => r.status).sort((x, y) => x - y)).toEqual([
      201, 409, 409, 409,
    ]);
    for (const r of results.filter((r) => r.status === 409)) {
      expect(r.body).toMatchObject({ errorCode: 'alert_contact_duplicate' });
    }
  });

  it('so da xoa thi them lai duoc', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    await call(
      tokens.A_CHU,
      'delete',
      `/alert-contacts/${(body as ContactBody).id}`,
    ).expect(204);
    await add(tokens.A_CHU).expect(201);
  });

  it('ban ma khong giai ma duoc thi bo qua, van them duoc', async () => {
    // Dòng mã bằng khoá máy chủ không có (như mất khoá cũ): không so được, cũng không gửi được.
    const id = '00000000-0000-4000-8000-0000000000aa';
    const foreign = new FieldCrypto(`1:${randomBytes(32).toString('base64')}`);
    await pool.query(
      `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
       SELECT $1, $2, 'Cũ', $3, '567', id FROM staff WHERE hotel_id = $2 AND code = 'CHU'`,
      [
        id,
        hotelA,
        foreign.encrypt('+84901234567', alertContactContext(hotelA, id)),
      ],
    );
    await add(tokens.A_CHU).expect(201);
  });
});

describe('xoa so', () => {
  it('xoa ban ma, giu dong, xoa lai khong ghi nhat ky lan hai', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    const { id } = body as ContactBody;
    await call(tokens.A_QL, 'delete', `/alert-contacts/${id}`).expect(204);
    await call(tokens.A_CHU, 'delete', `/alert-contacts/${id}`).expect(204);

    const { rows } = await pool.query(
      `SELECT phone_encrypted, phone_last3, is_active, removed_by IS NOT NULL AS removed
       FROM alert_contacts WHERE id = $1`,
      [id],
    );
    expect(rows[0]).toEqual({
      phone_encrypted: null,
      phone_last3: '567',
      is_active: false,
      removed: true,
    });
    expect((await auditOf(id)).map((e) => e.action)).toEqual([
      'alert_contact.created',
      'alert_contact.removed',
    ]);
    const list = await call(tokens.A_CHU, 'get', '/alert-contacts').expect(200);
    expect((list.body as { contacts: unknown[] }).contacts).toEqual([]);
  });

  it('xoa xong thi them duoc so moi', async () => {
    const first = await add(tokens.A_CHU, 'Một').expect(201);
    await add(tokens.A_CHU, 'Hai', PHONE_2).expect(201);
    await call(
      tokens.A_CHU,
      'delete',
      `/alert-contacts/${(first.body as ContactBody).id}`,
    ).expect(204);
    await add(tokens.A_CHU, 'Ba').expect(201);
  });

  it('id khong ton tai thi 404, id sai dang thi 400', async () => {
    await call(tokens.A_CHU, 'delete', `/alert-contacts/${UNKNOWN}`).expect(
      404,
    );
    await call(tokens.A_CHU, 'delete', '/alert-contacts/abc').expect(400);
  });
});

describe('database', () => {
  it('chan so dien thoai trong nhan va bat lai so da xoa', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    const { id } = body as ContactBody;
    await expect(
      pool.query(
        `UPDATE alert_contacts SET label = 'Goi 0901234567' WHERE id = $1`,
        [id],
      ),
    ).rejects.toThrow(/nhan khong duoc chua so dien thoai/);
    await call(tokens.A_CHU, 'delete', `/alert-contacts/${id}`).expect(204);
    await expect(
      pool.query(
        `UPDATE alert_contacts SET is_active = true, phone_encrypted = 'v1.abc',
           removed_at = NULL, removed_by = NULL WHERE id = $1`,
        [id],
      ),
    ).rejects.toThrow(/khong bat lai/);
  });

  // Chèn thẳng bằng SQL, bản mã thật để xoá và xoay khoá chạy được.
  const insertRaw = (id: string, label: string, db: pg.ClientBase | pg.Pool) =>
    db.query(
      `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
       SELECT $1, $2, $3, $4, '567', id FROM staff WHERE hotel_id = $2 AND code = 'CHU'`,
      [
        id,
        hotelA,
        label,
        new FieldCrypto(KEYS).encrypt(
          '+84901234567',
          alertContactContext(hotelA, id),
        ),
      ],
    );
  const RAW_ID = '00000000-0000-4000-8000-0000000000bb';
  const FULLWIDTH = 'Gọi ０９０１２３４５６７';

  it('chan so dien thoai viet bang chu so toan kho', async () => {
    await add(tokens.A_CHU, FULLWIDTH).expect(400);
    await expect(insertRaw(RAW_ID, FULLWIDTH, pool)).rejects.toMatchObject({
      constraint: 'alert_contacts_label_no_phone',
    });
    // Ít chữ số thì vẫn nhận, lưu nguyên như người dùng gõ.
    await insertRaw(RAW_ID, 'Quầy ０１', pool);
    await expect(
      pool.query('UPDATE alert_contacts SET label = $2 WHERE id = $1', [
        RAW_ID,
        FULLWIDTH,
      ]),
    ).rejects.toMatchObject({ constraint: 'alert_contacts_label_no_phone' });
    const { rows } = await pool.query(
      'SELECT label FROM alert_contacts WHERE id = $1',
      [RAW_ID],
    );
    expect(rows).toEqual([{ label: 'Quầy ０１' }]);
  });

  it('dong cu da co nhan xau van xoay khoa, xoa duoc, khong bat lai duoc', async () => {
    // Giả lập dòng có từ trước migration: tắt trigger trong đúng transaction chèn.
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        'ALTER TABLE alert_contacts DISABLE TRIGGER alert_contacts_check',
      );
      await insertRaw(RAW_ID, FULLWIDTH, client);
      await client.query(
        'ALTER TABLE alert_contacts ENABLE TRIGGER alert_contacts_check',
      );
      await client.query('COMMIT');
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally {
      client.release();
    }

    const rotated = new FieldCrypto(
      `${KEYS},2:${randomBytes(32).toString('base64')}`,
    );
    const db = {
      query: async <T extends object>(sql: string, params?: unknown[]) =>
        (await pool.query<T>(sql, params)).rows,
    };
    expect(await rekeyAlertContacts(db, rotated)).toMatchObject({
      reencrypted: 1,
      failed: [],
      remaining: { '2': 1 },
    });

    // Đổi sang nhãn xấu khác thì vẫn chặn.
    await expect(
      pool.query('UPDATE alert_contacts SET label = $2 WHERE id = $1', [
        RAW_ID,
        `${FULLWIDTH} a`,
      ]),
    ).rejects.toMatchObject({ constraint: 'alert_contacts_label_no_phone' });

    await call(tokens.A_CHU, 'delete', `/alert-contacts/${RAW_ID}`).expect(204);
    await expect(
      pool.query(
        `UPDATE alert_contacts SET is_active = true, phone_encrypted = 'v1.abc',
           removed_at = NULL, removed_by = NULL WHERE id = $1`,
        [RAW_ID],
      ),
    ).rejects.toMatchObject({ constraint: 'alert_contacts_no_reactivate' });
  });
});

describe('thieu khoa ma hoa', () => {
  let bare: INestApplication<App>;

  beforeAll(async () => {
    bare = await createApp(undefined);
  });
  afterAll(async () => {
    await bare?.close();
    process.env[FIELD_KEYS_ENV] = KEYS;
  });

  it('may chu van chay, chi tat them so', async () => {
    const { body } = await add(tokens.A_CHU).expect(201);
    await request(bare.getHttpServer()).get('/health').expect(200);
    const list = await call(
      tokens.A_CHU,
      'get',
      '/alert-contacts',
      undefined,
      bare,
    ).expect(200);
    expect(list.body).toMatchObject({ encryptionAvailable: false });
    expect((list.body as { contacts: unknown[] }).contacts).toHaveLength(1);
    const refused = await add(tokens.A_CHU, 'Hai', PHONE, bare).expect(503);
    expect(refused.body).toMatchObject({
      errorCode: 'field_encryption_unavailable',
    });
    // Xoá không cần khoá.
    await call(
      tokens.A_CHU,
      'delete',
      `/alert-contacts/${(body as ContactBody).id}`,
      undefined,
      bare,
    ).expect(204);
  });

  it('khoa sai dinh dang cung chi tat tinh nang', async () => {
    const broken = await createApp('1:ngan-qua');
    try {
      await add(tokens.A_CHU, 'Quầy', PHONE, broken).expect(503);
      await request(broken.getHttpServer()).get('/health').expect(200);
    } finally {
      await broken.close();
    }
  });
});
