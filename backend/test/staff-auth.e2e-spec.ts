import { Controller, Get, INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffPolicy } from '../src/staff/staff.policy.js';
import { StaffService } from '../src/staff/staff.service.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
// Mọi mật khẩu tạm đã sinh, để cuối cùng kiểm là không cái nào lọt vào nhật ký.
const issued: string[] = [];

// Route thử: quên khai quyền, và một quyền chưa có API thật.
@Controller('probe')
class ProbeController {
  @Get('undeclared')
  undeclared() {
    return 'lot';
  }

  @Can(StaffPolicy, 'approvePayments')
  @Get('payments')
  payments() {
    return 'ok';
  }
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let passwordHash: string;
let hotelA: string;
let hotelB: string;

async function createApp(throttled: boolean) {
  const { AppModule } = await import('../src/app.module.js');
  const builder = Test.createTestingModule({
    imports: [AppModule],
    controllers: [ProbeController],
  })
    .overrideProvider(PasswordHasher)
    .useValue(new PasswordHasher({ logN: 10 }));
  if (!throttled) {
    builder.overrideGuard(ThrottlerGuard).useValue({ canActivate: () => true });
  }
  const created = (await builder.compile()).createNestApplication<
    INestApplication<App>
  >();
  await created.init();
  return created;
}

async function addStaff(
  hotelId: string,
  code: string,
  role: StaffRole,
  mustChange = false,
): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, $2, $2, $3, $4, $5) RETURNING id`,
    [hotelId, code, role, passwordHash, mustChange],
  );
  return rows[0].id;
}

const http = () => request(app.getHttpServer());
const login = (staffCode: string, password = PASSWORD, hotelCode = 'KSA') =>
  http().post('/auth/login').send({ hotelCode, staffCode, password });

async function tokenOf(
  staffCode: string,
  password = PASSWORD,
  hotelCode = 'KSA',
): Promise<string> {
  const response = await login(staffCode, password, hotelCode).expect(200);
  return (response.body as { token: string }).token;
}

const call = (
  token: string,
  method: 'get' | 'post' | 'patch',
  path: string,
  body?: object,
) => http()[method](path).set('Authorization', `Bearer ${token}`).send(body);

const actions = async (targetId: string) =>
  (
    await pool.query<{ action: string }>(
      'SELECT action FROM audit_log WHERE target_id = $1 OR actor_id::text = $1 ORDER BY id',
      [targetId],
    )
  ).rows.map((r) => r.action);

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  passwordHash = await new PasswordHasher({ logN: 10 }).hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);
  await addStaff(hotelA, 'CHU', 'owner');
  await addStaff(hotelA, 'QL', 'manager');
  await addStaff(hotelA, 'LT', 'receptionist');
  await addStaff(hotelA, 'KT', 'accountant');
  await addStaff(hotelB, 'CHU', 'owner');
  app = await createApp(false);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('đăng nhập', () => {
  it('đúng mật khẩu thì vào được, phiên dài 12 giờ, không trả về hash', async () => {
    const response = await login('lt ').expect(200);
    const body = response.body as { token: string; expiresAt: string };
    const hours = (Date.parse(body.expiresAt) - Date.now()) / 3_600_000;
    expect(hours).toBeGreaterThan(11.9);
    expect(hours).toBeLessThan(12.1);
    expect(response.text).not.toMatch(/hash/i);
    const me = await call(body.token, 'get', '/auth/me').expect(200);
    expect(me.body).toMatchObject({
      code: 'LT',
      role: 'receptionist',
      hotelId: hotelA,
    });
    expect(me.body).not.toHaveProperty('sessionId');
  });

  it('database không chứa token gốc', async () => {
    const token = await tokenOf('LT');
    const { rows } = await pool.query<{ dump: string }>(
      'SELECT string_agg(s::text, $1) AS dump FROM staff_sessions s',
      ['|'],
    );
    expect(rows[0].dump).not.toContain(token);
    expect(rows[0].dump).not.toContain(Buffer.from(token).toString('hex'));
  });

  it('sai mật khẩu, sai mã nhân viên, sai mã khách sạn đều trả về giống hệt nhau', async () => {
    const id = await addStaff(hotelA, 'SAI1', 'receptionist');
    const wrong = await login('SAI1', 'khong-dung').expect(401);
    const unknown = await login('KHONGCO', 'khong-dung').expect(401);
    const hotel = await login('SAI1', PASSWORD, 'KHONGCO').expect(401);
    expect(unknown.body).toEqual(wrong.body);
    expect(hotel.body).toEqual(wrong.body);
    expect(await actions(id)).toEqual(['auth.login_failed']);
  });

  it('sai 5 lần thì khoá 15 phút, kể cả khi sau đó nhập đúng', async () => {
    const id = await addStaff(hotelA, 'KHOA', 'receptionist');
    for (let i = 0; i < 5; i++) await login('KHOA', 'khong-dung').expect(401);
    await login('KHOA').expect(401);
    expect((await actions(id)).at(-1)).toBe('auth.locked');
    const { rows } = await pool.query<{ minutes: number }>(
      `SELECT extract(epoch FROM locked_until - now())::float / 60 AS minutes
       FROM staff_login_counters WHERE staff_id = $1 AND source <> 'account'`,
      [id],
    );
    expect(rows).toHaveLength(1);
    expect(rows[0].minutes).toBeGreaterThan(14);
    expect(rows[0].minutes).toBeLessThanOrEqual(15);
    await pool.query(
      `UPDATE staff_login_counters SET locked_until = now() - interval '1 second'
       WHERE staff_id = $1 AND source <> 'account'`,
      [id],
    );
    await login('KHOA').expect(200);
  });

  it('đăng nhập đúng thì đếm lại từ đầu, kể cả ở lần thứ 5', async () => {
    const id = await addStaff(hotelA, 'DEM', 'receptionist');
    for (let i = 0; i < 4; i++) await login('DEM', 'khong-dung').expect(401);
    await login('DEM').expect(200);
    const { rows } = await pool.query(
      'SELECT source, failed_attempts, locked_until FROM staff_login_counters WHERE staff_id = $1',
      [id],
    );
    // Địa chỉ này đếm lại từ đầu; bộ đếm chung chỉ trả lại lượt vừa đúng.
    expect(rows).toEqual([
      { source: 'account', failed_attempts: 4, locked_until: null },
    ]);
  });

  describe('đếm theo địa chỉ mạng (câu 76)', () => {
    const PROXY = 'loopback';
    beforeAll(() => {
      app.getHttpAdapter().getInstance().set('trust proxy', PROXY);
    });
    afterAll(() => {
      app.getHttpAdapter().getInstance().set('trust proxy', false);
    });
    const from = (ip: string, code: string, password = PASSWORD) =>
      login(code, password).set('x-forwarded-for', ip);

    it('người ngoài gõ sai không khoá được máy quầy', async () => {
      await addStaff(hotelA, 'MANG1', 'receptionist');
      for (let i = 0; i < 8; i++) {
        await from('198.51.100.1', 'MANG1', 'khong-dung').expect(401);
      }
      await from('198.51.100.1', 'MANG1').expect(401);
      await from('203.0.113.5', 'MANG1').expect(200);
      // Máy quầy vào được cũng không gỡ khoá cho người ngoài.
      await from('198.51.100.1', 'MANG1').expect(401);
    });

    it('dò từ nhiều địa chỉ: tới trần 30 lượt thì khoá mọi nơi; đặt lại mật khẩu thì gỡ', async () => {
      const id = await addStaff(hotelA, 'MANG2', 'receptionist');
      for (let host = 1; host <= 8; host++) {
        await Promise.all(
          Array.from({ length: 4 }, () =>
            from(`198.51.100.${host}`, 'MANG2', 'khong-dung').expect(401),
          ),
        );
      }
      const log = await actions(id);
      expect(log).toHaveLength(30);
      expect(log.filter((a) => a === 'auth.locked')).toHaveLength(1);
      // Gõ đúng lúc đang khoá chung: từ chối, nhưng không trừ lượt của địa chỉ này.
      for (let i = 0; i < 5; i++) {
        await from('203.0.113.5', 'MANG2').expect(401);
      }
      await pool.query(
        `UPDATE staff_login_counters SET locked_until = now() - interval '1 second'
         WHERE staff_id = $1 AND source = 'account'`,
        [id],
      );
      await from('203.0.113.5', 'MANG2').expect(200);
      for (let i = 0; i < 5; i++) {
        await from('203.0.113.5', 'MANG2', 'khong-dung').expect(401);
      }
      await from('203.0.113.5', 'MANG2').expect(401);

      const { temporaryPassword } = (
        await call(
          await tokenOf('QL'),
          'post',
          `/staff/${id}/reset-password`,
        ).expect(200)
      ).body as { temporaryPassword: string };
      issued.push(temporaryPassword);
      await from('203.0.113.5', 'MANG2', temporaryPassword).expect(200);
    });

    it('gõ sai cũng dọn dòng đếm quá một ngày của tài khoản đó', async () => {
      const id = await addStaff(hotelA, 'MANG5', 'receptionist');
      const other = await addStaff(hotelA, 'MANG6', 'receptionist');
      for (const [staff, source, age] of [
        [id, 'cu', '25 hours'],
        [id, 'moi', '23 hours'],
        [id, 'account', '25 hours'],
        [other, 'cu', '25 hours'],
      ]) {
        await pool.query(
          `INSERT INTO staff_login_counters (staff_id, source, failed_attempts, window_start)
           VALUES ($1, $2, 1, now() - $3::interval)`,
          [staff, source, age],
        );
      }
      await from('198.51.100.9', 'MANG5', 'khong-dung').expect(401);
      const sources = async (staff: string) =>
        (
          await pool.query<{ source: string }>(
            'SELECT source FROM staff_login_counters WHERE staff_id = $1',
            [staff],
          )
        ).rows.map((r) => r.source);
      const left = await sources(id);
      expect(left).toHaveLength(3);
      expect(left).toEqual(expect.arrayContaining(['account', 'moi']));
      expect(await sources(other)).toEqual(['cu']);
    });

    it('đổi mật khẩu cũng đếm theo địa chỉ', async () => {
      await addStaff(hotelA, 'MANG4', 'receptionist');
      const { token } = (await from('203.0.113.5', 'MANG4').expect(200))
        .body as { token: string };
      const change = (ip: string, currentPassword: string) =>
        call(token, 'post', '/auth/change-password', {
          currentPassword,
          newPassword: 'mat-khau-moi-9',
        }).set('x-forwarded-for', ip);
      for (let i = 0; i < 5; i++) {
        await change('198.51.100.1', 'khong-dung').expect(400);
      }
      await change('198.51.100.1', PASSWORD).expect(400);
      await change('203.0.113.5', PASSWORD).expect(204);
    });

    it('lượt sai cũ hơn 15 phút không cộng dồn', async () => {
      const id = await addStaff(hotelA, 'MANG3', 'receptionist');
      for (let i = 0; i < 4; i++) {
        await from('198.51.100.1', 'MANG3', 'khong-dung').expect(401);
      }
      await pool.query(
        `UPDATE staff_login_counters SET window_start = now() - interval '16 minutes'
         WHERE staff_id = $1`,
        [id],
      );
      await from('198.51.100.1', 'MANG3', 'khong-dung').expect(401);
      await from('198.51.100.1', 'MANG3').expect(200);
    });
  });

  it('gửi 20 yêu cầu cùng lúc cũng chỉ thử được 5 mật khẩu', async () => {
    const id = await addStaff(hotelA, 'DUA', 'receptionist');
    await Promise.all(
      Array.from({ length: 20 }, () => login('DUA', 'khong-dung').expect(401)),
    );
    expect(await actions(id)).toHaveLength(5);
  });

  it('tài khoản bị khoá không đăng nhập được', async () => {
    const id = await addStaff(hotelA, 'NGHI', 'receptionist');
    await pool.query('UPDATE staff SET is_active = false WHERE id = $1', [id]);
    await login('NGHI').expect(401);
  });

  it('lỗi nhập liệu không lặp lại mật khẩu', async () => {
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode: '!', staffCode: 'LT', password: 'bi-mat-cua-toi' })
      .expect(400);
    expect(response.text).not.toContain('bi-mat-cua-toi');
    const tooLong = 'bi-mat-cua-toi'.repeat(10);
    const long = await login('LT', tooLong).expect(400);
    expect(long.text).not.toContain('bi-mat-cua-toi');
  });

  it('gửi kèm token cũ vẫn đăng nhập lại được', async () => {
    await http()
      .post('/auth/login')
      .set('Authorization', 'Bearer token-het-han')
      .send({ hotelCode: 'KSA', staffCode: 'LT', password: PASSWORD })
      .expect(200);
  });

  it('mật khẩu bị đặt lại đúng lúc đang kiểm thì không mở được phiên', async () => {
    const id = await addStaff(hotelA, 'DUA2', 'receptionist');
    const hasher = app.get(PasswordHasher);
    const verify = hasher.verify.bind(hasher);
    const spy = vi
      .spyOn(hasher, 'verify')
      .mockImplementationOnce(async (password, hash) => {
        const valid = await verify(password, hash);
        await pool.query(
          `UPDATE staff SET password_hash = 'khac' WHERE id = $1`,
          [id],
        );
        return valid;
      });
    await login('DUA2').expect(401);
    spy.mockRestore();
    expect(await actions(id)).toEqual([]);
  });
});

describe('phiên', () => {
  it('không có token, token sai hoặc hết hạn thì 401', async () => {
    await http().get('/auth/me').expect(401);
    await call('token-bia', 'get', '/auth/me').expect(401);
    const id = await addStaff(hotelA, 'HETHAN', 'receptionist');
    const token = await tokenOf('HETHAN');
    await call(token, 'get', '/auth/me').expect(200);
    await pool.query(
      `UPDATE staff_sessions SET expires_at = now() - interval '1 second' WHERE staff_id = $1`,
      [id],
    );
    await call(token, 'get', '/auth/me').expect(401);
  });

  it('đăng xuất chỉ huỷ phiên đang dùng', async () => {
    const first = await tokenOf('LT');
    const second = await tokenOf('LT');
    await call(first, 'post', '/auth/logout').expect(204);
    await call(first, 'get', '/auth/me').expect(401);
    await call(second, 'get', '/auth/me').expect(200);
  });

  it('quản lý thu hồi phiên thì mọi máy mất hiệu lực ngay', async () => {
    const id = await addStaff(hotelA, 'THUHOI', 'receptionist');
    const tokens = [await tokenOf('THUHOI'), await tokenOf('THUHOI')];
    const manager = await tokenOf('QL');
    const response = await call(
      manager,
      'post',
      `/staff/${id}/revoke-sessions`,
    ).expect(200);
    expect(response.body).toEqual({ revoked: 2 });
    for (const token of tokens) {
      await call(token, 'get', '/auth/me').expect(401);
    }
  });
});

describe('mật khẩu', () => {
  it('mật khẩu tạm chỉ dùng để đổi mật khẩu', async () => {
    const owner = await tokenOf('CHU');
    const created = await call(owner, 'post', '/staff', {
      code: 'ql2',
      displayName: 'Quản lý 2',
      role: 'manager',
    }).expect(201);
    const { temporaryPassword } = created.body as { temporaryPassword: string };
    issued.push(temporaryPassword);
    const token = await tokenOf('QL2', temporaryPassword);
    const otherDevice = await tokenOf('QL2', temporaryPassword);

    const blocked = await call(token, 'get', '/staff').expect(403);
    expect(blocked.body).toMatchObject({
      errorCode: 'password_change_required',
    });
    const change = (currentPassword: string, newPassword: string) =>
      call(token, 'post', '/auth/change-password', {
        currentPassword,
        newPassword,
      });
    await change(temporaryPassword, 'ngan').expect(400);
    await change(temporaryPassword, temporaryPassword).expect(400);
    await change(temporaryPassword, 'mat-khau-ql2').expect(400);
    await change('khong-dung', 'mat-khau-moi-9').expect(400);
    const me = await call(token, 'get', '/auth/me').expect(200);
    expect((await actions((me.body as { id: string }).id)).at(-1)).toBe(
      'auth.password_change_failed',
    );
    await change(temporaryPassword, 'mat-khau-moi-9').expect(204);

    await call(token, 'get', '/staff').expect(200);
    await call(otherDevice, 'get', '/auth/me').expect(401);
    await login('QL2', temporaryPassword).expect(401);
    await login('QL2', 'mat-khau-moi-9').expect(200);
  });

  it('đặt lại mật khẩu gỡ tạm khoá, huỷ phiên cũ và mật khẩu cũ', async () => {
    const id = await addStaff(hotelA, 'QUEN', 'receptionist');
    const old = await tokenOf('QUEN');
    for (let i = 0; i < 5; i++) await login('QUEN', 'khong-dung').expect(401);
    const response = await call(
      await tokenOf('QL'),
      'post',
      `/staff/${id}/reset-password`,
    ).expect(200);
    const { temporaryPassword } = response.body as {
      temporaryPassword: string;
    };
    issued.push(temporaryPassword);
    await call(old, 'get', '/auth/me').expect(401);
    await login('QUEN').expect(401);
    const again = await login('QUEN', temporaryPassword).expect(200);
    expect(again.body).toMatchObject({ staff: { mustChangePassword: true } });
  });

  it('lệnh tạo chủ: tạo mới, cấp lại, từ chối mã của người khác', async () => {
    const service = app.get(StaffService);
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO hotels (name) VALUES ('C') RETURNING id`,
    );
    const input = { hotelCode: 'KSC', staffCode: 'CHU', displayName: 'Chủ C' };
    await expect(service.provisionOwner(input)).rejects.toThrow(/khách sạn/);
    const first = await service.provisionOwner({
      ...input,
      hotelId: rows[0].id,
    });
    issued.push(first.temporaryPassword);
    expect(first.created).toBe(true);
    await login('CHU', first.temporaryPassword, 'KSC').expect(200);
    const second = await service.provisionOwner(input);
    expect(second.created).toBe(false);
    await login('CHU', first.temporaryPassword, 'KSC').expect(401);
    await expect(
      service.provisionOwner({ ...input, hotelCode: 'KSA', staffCode: 'LT' }),
    ).rejects.toThrow(/không phải chủ/);
  });
});

describe('quyền', () => {
  it('route công khai mở, route quên khai quyền bị chặn', async () => {
    await http().get('/health').expect(200);
    await http().get('/probe/undeclared').expect(401);
    const owner = await tokenOf('CHU');
    await call(owner, 'get', '/probe/undeclared').expect(403);
  });

  it('chỉ chủ duyệt tiền; lễ tân không vào quản lý nhân viên hay nhật ký', async () => {
    const receptionist = await tokenOf('LT');
    await call(receptionist, 'get', '/probe/payments').expect(403);
    await call(receptionist, 'get', '/staff').expect(403);
    await call(receptionist, 'get', '/audit-log').expect(403);
    await call(await tokenOf('KT'), 'get', '/probe/payments').expect(403);
    await call(await tokenOf('QL'), 'get', '/probe/payments').expect(403);
    await call(await tokenOf('CHU'), 'get', '/probe/payments').expect(200);
    await call(await tokenOf('QL'), 'get', '/audit-log').expect(403);
  });

  it('quản lý chỉ quản lý lễ tân, không tự nâng quyền cho ai', async () => {
    const manager = await tokenOf('QL');
    const create = (code: string, role: string) =>
      call(manager, 'post', '/staff', { code, displayName: code, role });
    await create('XQL', 'manager').expect(403);
    await create('XCHU', 'owner').expect(403);
    const created = await create('LT9', 'receptionist').expect(201);
    const { id } = (created.body as { staff: { id: string } }).staff;
    await create('LT9', 'receptionist').expect(409);
    await call(manager, 'patch', `/staff/${id}`, { role: 'owner' }).expect(403);
    const staff = await call(manager, 'get', '/staff').expect(200);
    const list = staff.body as { id: string; code: string; role: string }[];
    expect(list.find((s) => s.id === id)?.role).toBe('receptionist');
    for (const code of ['CHU', 'KT']) {
      const target = list.find((s) => s.code === code)!.id;
      await call(manager, 'post', `/staff/${target}/reset-password`).expect(
        403,
      );
      await call(manager, 'patch', `/staff/${target}`, {
        isActive: false,
      }).expect(403);
    }
  });

  it('không tự khoá hay đặt lại mật khẩu của chính mình', async () => {
    const owner = await tokenOf('CHU');
    const me = await call(owner, 'get', '/auth/me');
    const { id } = me.body as { id: string };
    await call(owner, 'patch', `/staff/${id}`, { isActive: false }).expect(403);
    await call(owner, 'post', `/staff/${id}/reset-password`).expect(403);
    // PostgreSQL coi uuid viết hoa là cùng một người.
    const upper = id.toUpperCase();
    await call(owner, 'patch', `/staff/${upper}`, { isActive: false }).expect(
      403,
    );
    await call(owner, 'post', `/staff/${upper}/reset-password`).expect(403);
  });

  it('quản lý bị khoá giữa chừng thì thao tác đang dở bị huỷ', async () => {
    const owner = await tokenOf('CHU');
    const managerId = await addStaff(hotelA, 'QLX', 'manager');
    const targetId = await addStaff(hotelA, 'LTX', 'receptionist');
    const hasher = app.get(PasswordHasher);
    const hash = hasher.hash.bind(hasher);
    for (const [path, body] of [
      ['/staff', { code: 'LTY', displayName: 'x', role: 'receptionist' }],
      [`/staff/${targetId}/reset-password`, undefined],
    ] as const) {
      await call(owner, 'patch', `/staff/${managerId}`, {
        isActive: true,
      }).expect(200);
      const manager = await tokenOf('QLX');
      const spy = vi
        .spyOn(hasher, 'hash')
        .mockImplementationOnce(async (password) => {
          await call(owner, 'patch', `/staff/${managerId}`, {
            isActive: false,
          }).expect(200);
          return hash(password);
        });
      await call(manager, 'post', path, body).expect(401);
      spy.mockRestore();
    }
    const { rowCount } = await pool.query(
      "SELECT 1 FROM staff WHERE code = 'LTY'",
    );
    expect(rowCount).toBe(0);
    await login('LTX').expect(200);
  });

  it('hai chủ khoá nhau cùng lúc thì chỉ một người thành công', async () => {
    const ids = [
      await addStaff(hotelA, 'CHU1', 'owner'),
      await addStaff(hotelA, 'CHU2', 'owner'),
    ];
    for (let round = 0; round < 5; round++) {
      await pool.query(
        'UPDATE staff SET is_active = true WHERE id = ANY($1::uuid[])',
        [ids],
      );
      const tokens = [await tokenOf('CHU1'), await tokenOf('CHU2')];
      const results = await Promise.all([
        call(tokens[0], 'patch', `/staff/${ids[1]}`, { isActive: false }),
        call(tokens[1], 'patch', `/staff/${ids[0]}`, { isActive: false }),
      ]);
      expect(results.map((r) => r.status).sort((a, b) => a - b)).toEqual([
        200, 401,
      ]);
    }
  });

  it('đổi vai trò hoặc khoá tài khoản thì phiên cũ mất ngay', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'DOI', 'receptionist');
    // Mật khẩu do Chủ đặt, không thì nâng vai trò bị đòi đặt lại (câu 73).
    await pool.query(
      'UPDATE staff SET password_by_owner = true WHERE id = $1',
      [id],
    );
    const before = await tokenOf('DOI');
    await call(owner, 'patch', `/staff/${id}`, { displayName: 'Tên' }).expect(
      200,
    );
    await call(before, 'get', '/auth/me').expect(200);
    await call(owner, 'patch', `/staff/${id}`, { role: 'manager' }).expect(200);
    await call(before, 'get', '/auth/me').expect(401);
    const after = await tokenOf('DOI');
    await call(after, 'get', '/staff').expect(200);
    await call(owner, 'patch', `/staff/${id}`, { isActive: false }).expect(200);
    await call(after, 'get', '/staff').expect(401);
    await call(owner, 'patch', `/staff/${id}`, {}).expect(400);
  });
});

describe('cách ly khách sạn', () => {
  it('chủ khách sạn B không thấy và không chạm được nhân viên khách sạn A', async () => {
    const id = await addStaff(hotelA, 'CHEO', 'receptionist');
    const victim = await tokenOf('CHEO');
    const ownerB = await tokenOf('CHU', PASSWORD, 'KSB');
    const list = await call(ownerB, 'get', '/staff').expect(200);
    expect((list.body as { code: string }[]).map((s) => s.code)).toEqual([
      'CHU',
    ]);
    await call(ownerB, 'patch', `/staff/${id}`, { isActive: false }).expect(
      404,
    );
    await call(ownerB, 'post', `/staff/${id}/reset-password`).expect(404);
    await call(ownerB, 'post', `/staff/${id}/revoke-sessions`).expect(404);
    await call(victim, 'get', '/auth/me').expect(200);
    // Cố chỉ định khách sạn khác trong body cũng bị từ chối.
    await call(ownerB, 'post', '/staff', {
      code: 'GIAN',
      displayName: 'x',
      role: 'owner',
      hotelId: hotelA,
    }).expect(400);
  });

  it('nhật ký chỉ có việc của khách sạn mình, phân trang được', async () => {
    const ownerB = await tokenOf('CHU', PASSWORD, 'KSB');
    const own = await call(ownerB, 'get', '/audit-log?limit=200').expect(200);
    expect(
      (own.body as { actorCode: string; action: string }[]).every(
        (r) => r.actorCode === 'CHU' && r.action === 'auth.login',
      ),
    ).toBe(true);
    const { rows } = await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM audit_log WHERE hotel_id = $1',
      [hotelB],
    );
    expect(own.body).toHaveLength(rows[0].n);

    const owner = await tokenOf('CHU');
    const page = await call(owner, 'get', '/audit-log?limit=2').expect(200);
    const last = (page.body as { id: string }[])[1].id;
    const next = await call(
      owner,
      'get',
      `/audit-log?limit=1&before=${last}`,
    ).expect(200);
    expect(Number((next.body as { id: string }[])[0].id)).toBeLessThan(
      Number(last),
    );
  });
});

describe('nhật ký', () => {
  it('kèm tên của id trong đích và chi tiết, không lấy của khách sạn khác', async () => {
    const make = async (hotelId: string, code: string) => {
      const { rows: type } = await pool.query<{ id: string }>(
        `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, $2, $3) RETURNING id`,
        [hotelId, code, `Hang ${code}`],
      );
      const { rows: room } = await pool.query<{ id: string }>(
        `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
        [hotelId, type[0].id, code],
      );
      const { rows: booking } = await pool.query<{ id: string }>(
        `INSERT INTO bookings (hotel_id, code, channel_code, hold_expires_at)
         VALUES ($1, $2, 'walk_in', now() + interval '10 minutes') RETURNING id`,
        [hotelId, `NKNK${code.slice(-1)}M`],
      );
      return { type: type[0].id, room: room[0].id, booking: booking[0].id };
    };
    const mine = await make(hotelA, 'NK2');
    const other = await make(hotelB, 'NK3');
    const unknown = '00000000-0000-4000-8000-000000000000';
    await pool.query(
      `INSERT INTO audit_log (hotel_id, action, target_type, target_id, details)
       VALUES ($1, 'booking.checked_in', 'booking', $2, $3)`,
      [
        hotelA,
        mine.booking,
        JSON.stringify({
          roomId: mine.room,
          roomTypeId: mine.type,
          toRoomId: other.room,
          paymentId: unknown,
          fromStatus: 'reserved',
        }),
      ],
    );
    const page = await call(
      await tokenOf('CHU'),
      'get',
      '/audit-log?limit=5',
    ).expect(200);
    const row = (
      page.body as { action: string; labels: Record<string, string> }[]
    ).find((r) => r.action === 'booking.checked_in')!;
    expect(row.labels).toEqual({
      [mine.booking]: 'NKNK2M',
      [mine.room]: 'NK2',
      [mine.type]: 'Hang NK2',
    });
  });

  it('không sửa, xoá được và không chứa mật khẩu', async () => {
    for (const sql of [
      `UPDATE audit_log SET action = 'a.b'`,
      'DELETE FROM audit_log',
      'TRUNCATE audit_log',
    ]) {
      await expect(pool.query(sql)).rejects.toMatchObject({
        constraint: 'audit_log_append_only',
      });
    }
    const { rows } = await pool.query<{ dump: string }>(
      'SELECT string_agg(a::text, $1) AS dump FROM audit_log a',
      ['|'],
    );
    expect(rows[0].dump).not.toMatch(/mat-khau|khong-dung/);
    expect(issued).toHaveLength(4);
    for (const password of issued) {
      expect(rows[0].dump).not.toContain(password);
    }
  });

  it('người thao tác phải thuộc đúng khách sạn', async () => {
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM staff WHERE hotel_id = $1 LIMIT 1',
      [hotelA],
    );
    await expect(
      pool.query(
        `INSERT INTO audit_log (hotel_id, actor_id, action) VALUES ($1, $2, 'a.b')`,
        [hotelB, rows[0].id],
      ),
    ).rejects.toMatchObject({ code: '23503' });
  });
});

describe('cấu hình thật', () => {
  it('khởi động được ở production và giới hạn đăng nhập theo IP', async () => {
    vi.stubEnv('NODE_ENV', 'production');
    const real = await createApp(true);
    try {
      const statuses: number[] = [];
      for (let i = 0; i < 21; i++) {
        const response = await request(real.getHttpServer())
          .post('/auth/login')
          .send({ hotelCode: 'KHONGCO', staffCode: 'LT', password: 'x' });
        statuses.push(response.status);
      }
      expect(statuses.slice(0, 20).every((s) => s === 401)).toBe(true);
      expect(statuses[20]).toBe(429);
    } finally {
      await real.close();
      vi.unstubAllEnvs();
    }
  });
});
