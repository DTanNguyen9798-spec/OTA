import {
  Controller,
  Get,
  INestApplication,
  UnauthorizedException,
} from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { DatabaseService } from '../src/database/database.service.js';
import { PaymentReviewService } from '../src/payment/payment-review.service.js';
import { StaffPolicy } from '../src/staff/staff.policy.js';
import { lockActor } from '../src/staff/lock-actor.js';
import { StaffService } from '../src/staff/staff.service.js';
import { StaffRole, StaffUser } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

// Chưa có API duyệt thật: hai route thử đứng chỗ cho hai quyền duyệt.
@Controller('probe')
class ProbeController {
  @Can(StaffPolicy, 'approvePayments')
  @Get('payments')
  payments() {
    return 'ok';
  }

  @Can(StaffPolicy, 'approveChannelBookings')
  @Get('channel-bookings')
  channelBookings() {
    return 'ok';
  }
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let passwordHash: string;
let hotelA: string;
let hotelB: string;

async function addStaff(
  hotelId: string,
  code: string,
  role: StaffRole,
): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash,
       must_change_password, password_by_owner)
     VALUES ($1, $2, $2, $3, $4, false, true) RETURNING id`,
    [hotelId, code, role, passwordHash],
  );
  return rows[0].id;
}

const http = () => request(app.getHttpServer());

async function tokenOf(staffCode: string, hotelCode = 'KSA'): Promise<string> {
  const response = await http()
    .post('/auth/login')
    .send({ hotelCode, staffCode, password: PASSWORD })
    .expect(200);
  return (response.body as { token: string }).token;
}

const call = (
  token: string,
  method: 'get' | 'put' | 'delete' | 'patch' | 'post',
  path: string,
  body?: object,
) => http()[method](path).set('Authorization', `Bearer ${token}`).send(body);

const grant = (token: string, id: string, permission: string) =>
  call(token, 'put', `/staff/${id}/permissions/${permission}`);
const revoke = (token: string, id: string, permission: string) =>
  call(token, 'delete', `/staff/${id}/permissions/${permission}`);

const audit = async (targetId: string) =>
  (
    await pool.query<{ action: string; details: Record<string, unknown> }>(
      `SELECT action, details FROM audit_log
       WHERE target_id = $1 AND action LIKE 'staff.%' ORDER BY id`,
      [targetId],
    )
  ).rows;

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
  await addStaff(hotelB, 'CHU', 'owner');

  const { AppModule } = await import('../src/app.module.js');
  const moduleRef = await Test.createTestingModule({
    imports: [AppModule],
    controllers: [ProbeController],
  })
    .overrideProvider(PasswordHasher)
    .useValue(new PasswordHasher({ logN: 10 }))
    .overrideGuard(ThrottlerGuard)
    .useValue({ canActivate: () => true })
    .compile();
  app = moduleRef.createNestApplication<INestApplication<App>>();
  await app.init();
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('quyền duyệt cấp riêng', () => {
  it('mặc định không ai ngoài Chủ duyệt được', async () => {
    await addStaff(hotelA, 'MD1', 'receptionist');
    await addStaff(hotelA, 'MD2', 'accountant');
    const owner = await tokenOf('CHU');
    const list = (await call(owner, 'get', '/staff').expect(200)).body as {
      code: string;
      permissions: string[];
    }[];
    expect(list.every((s) => s.permissions.length === 0)).toBe(true);
    for (const code of ['QL', 'MD1', 'MD2']) {
      const token = await tokenOf(code);
      await call(token, 'get', '/probe/payments').expect(403);
      await call(token, 'get', '/probe/channel-bookings').expect(403);
    }
    await call(owner, 'get', '/probe/payments').expect(200);
    await call(owner, 'get', '/probe/channel-bookings').expect(200);
  });

  it('Chủ cấp thì có ngay, thu thì mất ngay, không cần đăng nhập lại', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'KT1', 'accountant');
    const token = await tokenOf('KT1');

    const granted = await grant(owner, id, 'approve_payments').expect(200);
    expect(granted.body).toMatchObject({
      id,
      permissions: ['approve_payments'],
    });
    await call(token, 'get', '/probe/payments').expect(200);
    await call(token, 'get', '/probe/channel-bookings').expect(403);
    const me = await call(token, 'get', '/auth/me').expect(200);
    expect((me.body as { permissions: string[] }).permissions).toEqual([
      'approve_payments',
    ]);
    // Người được cấp quyền duyệt vẫn không cấp tiếp được cho ai.
    await grant(token, id, 'approve_channel_bookings').expect(403);

    // Cấp lại quyền đã có: không đổi, không ghi thêm nhật ký.
    await grant(owner, id, 'approve_payments').expect(200);
    await grant(owner, id, 'approve_channel_bookings').expect(200);
    await call(token, 'get', '/probe/channel-bookings').expect(200);

    const revoked = await revoke(owner, id, 'approve_payments').expect(200);
    expect((revoked.body as { permissions: string[] }).permissions).toEqual([
      'approve_channel_bookings',
    ]);
    await call(token, 'get', '/probe/payments').expect(403);
    await call(token, 'get', '/probe/channel-bookings').expect(200);
    await revoke(owner, id, 'approve_payments').expect(200);

    expect(await audit(id)).toEqual([
      {
        action: 'staff.permission_granted',
        details: { permission: 'approve_payments' },
      },
      {
        action: 'staff.permission_granted',
        details: { permission: 'approve_channel_bookings' },
      },
      {
        action: 'staff.permission_revoked',
        details: { permission: 'approve_payments' },
      },
    ]);
    const { rows } = await pool.query<{ actor: string }>(
      `SELECT a.code AS actor FROM audit_log l JOIN staff a ON a.id = l.actor_id
       WHERE l.target_id = $1`,
      [id],
    );
    expect(rows.every((r) => r.actor === 'CHU')).toBe(true);
  });

  it('duyệt kênh: cấp thì vào được, thu thì bị chặn ngay', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'LTK', 'receptionist');
    const token = await tokenOf('LTK');
    await call(token, 'get', '/probe/channel-bookings').expect(403);

    await grant(owner, id, 'approve_channel_bookings').expect(200);
    await call(token, 'get', '/probe/channel-bookings').expect(200);
    await call(token, 'get', '/probe/payments').expect(403);

    const revoked = await revoke(owner, id, 'approve_channel_bookings').expect(
      200,
    );
    expect((revoked.body as { permissions: string[] }).permissions).toEqual([]);
    await call(token, 'get', '/probe/channel-bookings').expect(403);
    await call(owner, 'get', '/probe/channel-bookings').expect(200);
  });

  it('chỉ Chủ cấp/thu; không cấp cho Chủ, cho mình, cho khách sạn khác', async () => {
    const owner = await tokenOf('CHU');
    const manager = await tokenOf('QL');
    const id = await addStaff(hotelA, 'LT1', 'receptionist');
    await grant(manager, id, 'approve_payments').expect(403);
    await grant(owner, id, 'approve_payments').expect(200);
    await revoke(manager, id, 'approve_payments').expect(403);

    const otherOwner = await addStaff(hotelA, 'CHU2', 'owner');
    await grant(owner, otherOwner, 'approve_payments').expect(409);
    const me = (await call(owner, 'get', '/auth/me').expect(200)).body as {
      id: string;
    };
    await grant(owner, me.id, 'approve_payments').expect(403);
    await grant(owner, id, 'duyet_het').expect(400);
    await grant(await tokenOf('CHU', 'KSB'), id, 'approve_payments').expect(
      404,
    );
    // Database cũng chặn cấp cho Chủ.
    await expect(
      pool.query(
        `INSERT INTO staff_permissions (staff_id, hotel_id, permission)
         VALUES ($1, $2, 'approve_payments')`,
        [otherOwner, hotelA],
      ),
    ).rejects.toMatchObject({ constraint: 'staff_permissions_not_owner' });
    // Người cấp phải cùng khách sạn.
    const ownerB = (
      await pool.query<{ id: string }>(
        `SELECT id FROM staff WHERE hotel_id = $1 AND code = 'CHU'`,
        [hotelB],
      )
    ).rows[0].id;
    await expect(
      pool.query(
        `INSERT INTO staff_permissions (staff_id, hotel_id, permission, granted_by)
         VALUES ($1, $2, 'approve_channel_bookings', $3)`,
        [id, hotelA, ownerB],
      ),
    ).rejects.toBeInstanceOf(pg.DatabaseError);
  });

  it('đổi vai trò hoặc khoá tài khoản thì thu mọi quyền duyệt, có nhật ký', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'LT2', 'receptionist');
    await grant(owner, id, 'approve_payments').expect(200);
    await grant(owner, id, 'approve_channel_bookings').expect(200);

    // Đổi tên không đụng quyền.
    const renamed = await call(owner, 'patch', `/staff/${id}`, {
      displayName: 'Tên mới',
    }).expect(200);
    expect((renamed.body as { permissions: string[] }).permissions).toEqual([
      'approve_channel_bookings',
      'approve_payments',
    ]);

    const promoted = await call(owner, 'patch', `/staff/${id}`, {
      role: 'manager',
    }).expect(200);
    expect((promoted.body as { permissions: string[] }).permissions).toEqual(
      [],
    );
    const token = await tokenOf('LT2');
    await call(token, 'get', '/probe/payments').expect(403);

    await grant(owner, id, 'approve_payments').expect(200);
    await call(owner, 'patch', `/staff/${id}`, { isActive: false }).expect(200);
    await grant(owner, id, 'approve_payments').expect(409);
    await call(owner, 'patch', `/staff/${id}`, { isActive: true }).expect(200);
    await call(await tokenOf('LT2'), 'get', '/probe/payments').expect(403);

    const updates = (await audit(id)).filter(
      (r) => r.action === 'staff.updated',
    );
    expect(updates.map((r) => r.details.permissionsRevoked)).toEqual([
      undefined,
      'approve_channel_bookings,approve_payments',
      'approve_payments',
      undefined,
    ]);
  });

  const permissionsOf = async (id: string) =>
    (
      await pool.query<{ permission: string }>(
        'SELECT permission FROM staff_permissions WHERE staff_id = $1 ORDER BY 1',
        [id],
      )
    ).rows.map((r) => r.permission);
  const resetPassword = async (token: string, id: string) => {
    const response = await call(token, 'post', `/staff/${id}/reset-password`);
    expect(response.status).toBe(200);
    return (response.body as { temporaryPassword: string }).temporaryPassword;
  };

  it('Quản lý đặt lại mật khẩu thì thu quyền duyệt, đăng nhập thay không duyệt được', async () => {
    const owner = await tokenOf('CHU');
    const manager = await tokenOf('QL');
    const id = await addStaff(hotelA, 'LT8', 'receptionist');
    await grant(owner, id, 'approve_payments').expect(200);
    await grant(owner, id, 'approve_channel_bookings').expect(200);

    // Đường khác của Quản lý: đổi tên giữ quyền (không lộ mật khẩu); khoá rồi mở khoá thì mất.
    await call(manager, 'patch', `/staff/${id}`, { displayName: 'X' }).expect(
      200,
    );
    expect(await permissionsOf(id)).toHaveLength(2);

    const temporaryPassword = await resetPassword(manager, id);
    expect(await permissionsOf(id)).toEqual([]);
    const login = async (password: string) =>
      (
        (
          await http()
            .post('/auth/login')
            .send({ hotelCode: 'KSA', staffCode: 'LT8', password })
            .expect(200)
        ).body as { token: string }
      ).token;
    const token = await login(temporaryPassword);
    const changed = await call(token, 'post', '/auth/change-password', {
      currentPassword: temporaryPassword,
      newPassword: PASSWORD,
    });
    expect(changed.status).toBeLessThan(300);
    await call(token, 'get', '/probe/payments').expect(403);
    await call(token, 'get', '/probe/channel-bookings').expect(403);

    // Chủ đặt lại, cấp lại rồi Quản lý khoá, mở khoá: quyền không sống lại.
    await resetPassword(owner, id);
    await grant(owner, id, 'approve_payments').expect(200);
    await call(manager, 'patch', `/staff/${id}`, { isActive: false }).expect(
      200,
    );
    await call(manager, 'patch', `/staff/${id}`, { isActive: true }).expect(
      200,
    );
    expect(await permissionsOf(id)).toEqual([]);

    const resets = (await audit(id)).filter(
      (r) => r.action === 'staff.password_reset',
    );
    expect(resets.map((r) => r.details.permissionsRevoked)).toEqual([
      'approve_channel_bookings,approve_payments',
      undefined,
    ]);
  });

  it('Chủ đặt lại mật khẩu thì giữ quyền duyệt', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'LT9', 'receptionist');
    await grant(owner, id, 'approve_payments').expect(200);
    await resetPassword(owner, id);
    expect(await permissionsOf(id)).toEqual(['approve_payments']);
    const [reset] = (await audit(id)).filter(
      (r) => r.action === 'staff.password_reset',
    );
    expect(reset.details).not.toHaveProperty('permissionsRevoked');
  });

  it.each([
    // Như `setPermission`: khoá dòng nhân viên rồi mới thêm quyền.
    ['cấp quyền', 'LT10', 'FOR UPDATE'],
    // Như `PaymentReviewService.lockActor`: lượt duyệt đang giữ khoá chia sẻ.
    ['duyệt tiền', 'LT11', 'FOR SHARE'],
  ])(
    'Quản lý đặt lại mật khẩu chờ lượt %s đang dở rồi mới thu quyền',
    async (_name, code, lock) => {
      const manager = await tokenOf('QL');
      const id = await addStaff(hotelA, code, 'receptionist');
      const holder = await pool.connect();
      try {
        await holder.query('BEGIN');
        await holder.query(`SELECT 1 FROM staff WHERE id = $1 ${lock}`, [id]);
        await holder.query(
          `INSERT INTO staff_permissions (staff_id, hotel_id, permission)
           VALUES ($1, $2, 'approve_payments')`,
          [id, hotelA],
        );
        const holderPid = (
          await holder.query<{ pid: number }>('SELECT pg_backend_pid() AS pid')
        ).rows[0].pid;
        const reset = resetPassword(manager, id).then(
          () => undefined,
          (error: unknown) => error,
        );
        await vi.waitFor(
          async () => {
            const { rows } = await pool.query<{ n: number }>(
              `SELECT count(*)::int AS n FROM pg_stat_activity
               WHERE $1 = ANY(pg_blocking_pids(pid))`,
              [holderPid],
            );
            expect(rows[0].n).toBeGreaterThan(0);
          },
          { timeout: 3_000, interval: 20 },
        );
        await holder.query('COMMIT');
        expect(await reset).toBeUndefined();
      } finally {
        await holder.query('ROLLBACK');
        holder.release();
      }
      expect(await permissionsOf(id)).toEqual([]);
    },
  );

  it('Chủ bị hạ vai trò thì không cấp được nữa, kể cả bằng phiên mới', async () => {
    const boss = await addStaff(hotelA, 'CHU3', 'owner');
    const target = await addStaff(hotelA, 'LT3', 'receptionist');
    const token = await tokenOf('CHU3');
    await pool.query(`UPDATE staff SET role = 'manager' WHERE id = $1`, [boss]);
    await grant(token, target, 'approve_payments').expect(403);
    await grant(await tokenOf('CHU3'), target, 'approve_payments').expect(403);
    const { rowCount } = await pool.query(
      'SELECT 1 FROM staff_permissions WHERE staff_id = $1',
      [target],
    );
    expect(rowCount).toBe(0);
  });

  it('lockActor đọc lại quyền duyệt trong transaction, không tin quyền cũ', async () => {
    const owner = await tokenOf('CHU');
    const id = await addStaff(hotelA, 'KT4', 'accountant');
    const token = await tokenOf('KT4');
    const me = (await call(token, 'get', '/auth/me').expect(200))
      .body as StaffUser;
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM staff_sessions WHERE staff_id = $1 AND revoked_at IS NULL',
      [id],
    );
    const actor = { ...me, sessionId: rows[0].id };
    const staff = app.get(StaffService) as unknown as {
      lockActor(tx: pg.ClientBase, actor: StaffUser): Promise<StaffUser>;
    };
    const db = app.get(DatabaseService);
    const lock = () => db.transaction((tx) => staff.lockActor(tx, actor));

    await grant(owner, id, 'approve_payments').expect(200);
    // `actor` vẫn mang quyền cũ (rỗng) lúc đọc /auth/me.
    expect((await lock()).permissions).toEqual(['approve_payments']);
    await revoke(owner, id, 'approve_payments').expect(200);
    expect((await lock()).permissions).toEqual([]);
  });

  it('lockActor loại phiên đã hết hạn, kể cả hết hạn giữa transaction', async () => {
    const id = await addStaff(hotelA, 'KT5', 'accountant');
    const token = await tokenOf('KT5');
    const me = (await call(token, 'get', '/auth/me').expect(200))
      .body as StaffUser;
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM staff_sessions WHERE staff_id = $1 AND revoked_at IS NULL',
      [id],
    );
    const actor = { ...me, sessionId: rows[0].id };
    type Locker = {
      lockActor(tx: pg.ClientBase, actor: StaffUser): Promise<StaffUser>;
    };
    const db = app.get(DatabaseService);
    for (const service of [
      app.get(StaffService),
      // Hàm dùng chung của duyệt chuyển khoản và khoá kỳ.
      { lockActor },
    ] as unknown as Locker[]) {
      const lock = (sleepSeconds = 0) =>
        db.transaction(async (tx) => {
          await tx.query('SELECT pg_sleep($1)', [sleepSeconds]);
          return service.lockActor(tx, actor);
        });
      const expireIn = (ms: number) =>
        pool.query(
          `UPDATE staff_sessions
           SET expires_at = clock_timestamp() + $2 * interval '1 millisecond' WHERE id = $1`,
          [actor.sessionId, ms],
        );
      await expireIn(60_000);
      expect((await lock()).role).toBe('accountant');
      // Còn hạn lúc transaction bắt đầu, hết hạn trước khi kiểm.
      await expireIn(1_000);
      await expect(lock(1.5)).rejects.toThrow(UnauthorizedException);
      await expireIn(-1_000);
      await expect(lock()).rejects.toThrow(UnauthorizedException);
    }
  });

  it.each([
    ['StaffService', StaffService],
    ['lockActor dùng chung', undefined],
  ])(
    '%s.lockActor chờ khoá xong thì đọc quyền và phiên mới nhất',
    async (name, type) => {
      const code = name === 'StaffService' ? 'KT6' : 'KT7';
      const id = await addStaff(hotelA, code, 'accountant');
      const token = await tokenOf(code);
      await grant(await tokenOf('CHU'), id, 'approve_payments').expect(200);
      const me = (await call(token, 'get', '/auth/me').expect(200))
        .body as StaffUser;
      const { rows } = await pool.query<{ id: string }>(
        'SELECT id FROM staff_sessions WHERE staff_id = $1 AND revoked_at IS NULL',
        [id],
      );
      const actor = { ...me, sessionId: rows[0].id };
      const service = (type ? app.get<unknown>(type) : { lockActor }) as {
        lockActor(tx: pg.ClientBase, actor: StaffUser): Promise<StaffUser>;
      };
      const db = app.get(DatabaseService);

      /** Người khác giữ khoá dòng nhân viên và chạy `sql`; chỉ nhả khi lockActor đã phải chờ. */
      const raceWith = async (sql: string) => {
        const holder = await pool.connect();
        try {
          await holder.query('BEGIN');
          await holder.query('SELECT 1 FROM staff WHERE id = $1 FOR UPDATE', [
            id,
          ]);
          await holder.query(sql, [id]);
          let pid = 0;
          const result = db
            .transaction(async (tx) => {
              const backend = await tx.query<{ pid: number }>(
                'SELECT pg_backend_pid() AS pid',
              );
              pid = backend.rows[0].pid;
              return service.lockActor(tx, actor);
            })
            .then(
              (user) => ({ user, error: undefined }),
              (error: unknown) => ({ user: undefined, error }),
            );
          await vi.waitFor(
            async () => {
              const { rows: blocked } = await pool.query<{ n: number }>(
                'SELECT cardinality(pg_blocking_pids($1)) AS n',
                [pid],
              );
              expect(blocked[0].n).toBeGreaterThan(0);
            },
            { timeout: 3_000, interval: 20 },
          );
          await holder.query('COMMIT');
          return await result;
        } finally {
          await holder.query('ROLLBACK');
          holder.release();
        }
      };

      const afterRevoke = await raceWith(
        'DELETE FROM staff_permissions WHERE staff_id = $1',
      );
      expect(afterRevoke.error).toBeUndefined();
      expect(afterRevoke.user?.permissions).toEqual([]);
      const afterLogout = await raceWith(
        'UPDATE staff_sessions SET revoked_at = now() WHERE staff_id = $1',
      );
      expect(afterLogout.error).toBeInstanceOf(UnauthorizedException);
    },
  );
});

describe('Chủ phải tự đặt mật khẩu trước khi cấp quyền (câu 73)', () => {
  const needed = { errorCode: 'owner_password_reset_required' };
  const reset = (token: string, id: string) =>
    call(token, 'post', `/staff/${id}/reset-password`);
  const createdBy = async (token: string, code: string) =>
    (
      (
        await call(token, 'post', '/staff', {
          code,
          displayName: code,
          role: 'receptionist',
        }).expect(201)
      ).body as { staff: { id: string } }
    ).staff.id;

  it('Quản lý tạo hoặc đặt lại: 409, không cấp, không nhật ký; Chủ đặt lại thì cấp được', async () => {
    const owner = await tokenOf('CHU');
    const manager = await tokenOf('QL');
    const id = await createdBy(manager, 'C73A');
    const refused = await grant(owner, id, 'approve_payments').expect(409);
    expect(refused.body).toMatchObject(needed);
    expect(
      (
        await pool.query(
          'SELECT 1 FROM staff_permissions WHERE staff_id = $1',
          [id],
        )
      ).rowCount,
    ).toBe(0);
    expect((await audit(id)).map((r) => r.action)).toEqual(['staff.created']);

    await reset(owner, id).expect(200);
    await grant(owner, id, 'approve_payments').expect(200);
    // Quản lý đặt lại: mất quyền, muốn cấp lại thì Chủ phải đặt lại lần nữa.
    await reset(manager, id).expect(200);
    expect(
      (await grant(owner, id, 'approve_payments').expect(409)).body,
    ).toMatchObject(needed);
  });

  it('nhân viên tự đổi mật khẩu Quản lý đưa: vẫn đòi Chủ đặt lại', async () => {
    const owner = await tokenOf('CHU');
    const id = await createdBy(await tokenOf('QL'), 'C73B');
    const { temporaryPassword } = (
      await reset(await tokenOf('QL'), id).expect(200)
    ).body as { temporaryPassword: string };
    const login = await http()
      .post('/auth/login')
      .send({
        hotelCode: 'KSA',
        staffCode: 'C73B',
        password: temporaryPassword,
      })
      .expect(200);
    await call(
      (login.body as { token: string }).token,
      'post',
      '/auth/change-password',
      { currentPassword: temporaryPassword, newPassword: 'mat-khau-rieng-1' },
    ).expect((r) => expect(r.status).toBeLessThan(300));
    await grant(owner, id, 'approve_payments').expect(409);
  });

  it.each(['owner', 'accountant', 'manager'])(
    'nâng lễ tân Quản lý tạo lên %s: 409 tới khi Chủ đặt lại mật khẩu',
    async (role) => {
      const owner = await tokenOf('CHU');
      const id = await createdBy(
        await tokenOf('QL'),
        `C73R${role[0].toUpperCase()}`,
      );
      const promote = () => call(owner, 'patch', `/staff/${id}`, { role });
      expect((await promote().expect(409)).body).toMatchObject(needed);
      const roleNow = async () =>
        (
          await pool.query<{ role: string }>(
            'SELECT role FROM staff WHERE id = $1',
            [id],
          )
        ).rows[0].role;
      expect(await roleNow()).toBe('receptionist');
      expect((await audit(id)).map((r) => r.action)).toEqual(['staff.created']);
      // Đổi tên hay khoá thì không đòi.
      await call(owner, 'patch', `/staff/${id}`, {
        displayName: 'Tên mới',
      }).expect(200);

      await reset(owner, id).expect(200);
      await promote().expect(200);
      expect(await roleNow()).toBe(role);
      // Hạ về lễ tân: quyền giảm, không đòi gì.
      await call(owner, 'patch', `/staff/${id}`, {
        role: 'receptionist',
      }).expect(200);
    },
  );

  it('đổi giữa Quản lý và Kế toán vẫn đòi; hạ một Chủ thì không', async () => {
    const owner = await tokenOf('CHU');
    const setRole = async (id: string, role: string) => {
      await pool.query(
        'UPDATE staff SET role = $2, password_by_owner = false WHERE id = $1',
        [id, role],
      );
    };
    const id = await createdBy(owner, 'C73M');
    await setRole(id, 'manager');
    await call(owner, 'patch', `/staff/${id}`, { role: 'accountant' }).expect(
      409,
    );
    await setRole(id, 'owner');
    await call(owner, 'patch', `/staff/${id}`, { role: 'accountant' }).expect(
      200,
    );
  });

  it('Chủ tạo tài khoản thì cấp được ngay', async () => {
    const owner = await tokenOf('CHU');
    const id = await createdBy(owner, 'C73C');
    await grant(owner, id, 'approve_payments').expect(200);
  });
});
