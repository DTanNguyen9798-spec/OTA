import { randomInt } from 'node:crypto';
import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { AuthorizationService } from '@nestjs/authorization';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { SessionService } from './session.service.js';
import { StaffPolicy } from './staff.policy.js';
import type {
  CreateStaff,
  ProvisionOwner,
  UpdateStaff,
} from './staff.schemas.js';
import type { StaffPermission, StaffRole, StaffUser } from './staff.types.js';

export interface StaffAccount {
  id: string;
  code: string;
  displayName: string;
  role: StaffRole;
  isActive: boolean;
  mustChangePassword: boolean;
  /** Quyền duyệt Chủ đã cấp riêng. Chủ luôn có mọi quyền duyệt nên danh sách này rỗng. */
  permissions: StaffPermission[];
}

const ACCOUNT = `id, code, display_name AS "displayName", role,
  is_active AS "isActive", must_change_password AS "mustChangePassword",
  ARRAY(SELECT sp.permission FROM staff_permissions sp
        WHERE sp.staff_id = staff.id ORDER BY sp.permission) AS permissions`;

// Bỏ các ký tự dễ đọc nhầm (0/O, 1/l/I) vì mật khẩu tạm thường được đọc miệng.
const ALPHABET = 'abcdefghjkmnpqrstuvwxyz23456789';
const newTemporaryPassword = () =>
  Array.from({ length: 12 }, () => ALPHABET[randomInt(ALPHABET.length)]).join(
    '',
  );

@Injectable()
export class StaffService {
  constructor(
    private readonly db: DatabaseService,
    private readonly passwords: PasswordHasher,
    private readonly sessions: SessionService,
    private readonly audit: AuditService,
    private readonly authorization: AuthorizationService,
  ) {}

  list(actor: StaffUser): Promise<StaffAccount[]> {
    return this.db.query<StaffAccount>(
      `SELECT ${ACCOUNT} FROM staff WHERE hotel_id = $1 ORDER BY code`,
      [actor.hotelId],
    );
  }

  /** Mật khẩu tạm chỉ trả về một lần; database giữ bản băm. */
  async create(
    actor: StaffUser,
    input: CreateStaff,
  ): Promise<{ staff: StaffAccount; temporaryPassword: string }> {
    const temporaryPassword = newTemporaryPassword();
    const passwordHash = await this.passwords.hash(temporaryPassword);
    try {
      const staff = await this.db.transaction(async (tx) => {
        const current = await this.lockActor(tx, actor);
        await this.authorizeRole(current, input.role);
        const { rows } = await tx.query<StaffAccount>(
          `INSERT INTO staff (hotel_id, code, display_name, role, password_hash,
             password_by_owner)
           VALUES ($1, $2, $3, $4, $5, $6) RETURNING ${ACCOUNT}`,
          [
            actor.hotelId,
            input.code,
            input.displayName,
            input.role,
            passwordHash,
            current.role === 'owner',
          ],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'staff.created',
          target: { type: 'staff', id: rows[0].id },
          details: { role: input.role },
        });
        return rows[0];
      });
      return { staff, temporaryPassword };
    } catch (error) {
      if (
        error instanceof pg.DatabaseError &&
        error.constraint === 'staff_hotel_code_key'
      ) {
        throw new ConflictException('Mã nhân viên đã có người dùng');
      }
      throw error;
    }
  }

  /**
   * Đổi vai trò hoặc khoá tài khoản thì đăng xuất mọi máy của người đó và thu mọi quyền
   * duyệt đã cấp: Chủ phải cấp lại nếu vẫn muốn người đó duyệt.
   *
   * Lên vai trò trên lễ tân cũng đòi mật khẩu do Chủ đặt như khi cấp quyền duyệt (câu 73):
   * Quản lý từng đặt mật khẩu cho lễ tân đó thì đăng nhập thay được bằng vai trò mới. Hạ
   * vai trò của một Chủ thì không đòi, vì quyền chỉ giảm.
   */
  async update(
    actor: StaffUser,
    staffId: string,
    input: UpdateStaff,
  ): Promise<StaffAccount> {
    return this.db.transaction(async (tx) => {
      const current = await this.lockActor(tx, actor, staffId);
      const target = await this.findTarget(tx, current, staffId);
      if (input.role) await this.authorizeRole(current, input.role);
      if (
        input.role !== undefined &&
        input.role !== target.role &&
        input.role !== 'receptionist' &&
        target.role !== 'owner'
      ) {
        await this.assertPasswordByOwner(tx, staffId);
      }
      // Thu trước UPDATE để RETURNING trả đúng danh sách quyền còn lại.
      const permissionsRevoked =
        (input.role !== undefined && input.role !== target.role) ||
        (input.isActive === false && target.isActive)
          ? await this.revokeAllPermissions(tx, staffId)
          : [];
      const { rows } = await tx.query<StaffAccount>(
        `UPDATE staff SET display_name = COALESCE($2, display_name),
           role = COALESCE($3, role), is_active = COALESCE($4, is_active)
         WHERE id = $1 RETURNING ${ACCOUNT}`,
        [
          staffId,
          input.displayName ?? null,
          input.role ?? null,
          input.isActive ?? null,
        ],
      );
      const updated = rows[0];
      const roleChanged = updated.role !== target.role;
      if (roleChanged || !updated.isActive) {
        await this.sessions.revokeAll(tx, staffId);
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'staff.updated',
        target: { type: 'staff', id: staffId },
        details: {
          ...(roleChanged && { fromRole: target.role, toRole: updated.role }),
          ...(updated.isActive !== target.isActive && {
            isActive: updated.isActive,
          }),
          ...(updated.displayName !== target.displayName && {
            displayNameChanged: true,
          }),
          // Nhật ký chỉ nhận giá trị đơn: nối các quyền bằng dấu phẩy.
          ...(permissionsRevoked.length > 0 && {
            permissionsRevoked: permissionsRevoked.join(','),
          }),
        },
      });
      return updated;
    });
  }

  /**
   * Chủ cấp (`granted = true`) hoặc thu quyền duyệt của một nhân viên. Gọi lại với cùng giá
   * trị thì không đổi gì và không ghi nhật ký. Không cần đăng xuất: quyền được đọc lại ở mỗi
   * request (`SessionService.findUser`).
   *
   * Cấp mới đòi mật khẩu tạm gần nhất do Chủ đặt (câu 73): Quản lý từng tạo tài khoản hay
   * đặt lại mật khẩu có thể còn đăng nhập thay được.
   */
  async setPermission(
    actor: StaffUser,
    staffId: string,
    permission: StaffPermission,
    granted: boolean,
  ): Promise<StaffAccount> {
    return this.db.transaction(async (tx) => {
      const current = await this.lockActor(tx, actor, staffId);
      // Đọc lại vai trò trong transaction: Chủ vừa bị hạ quyền không cấp tiếp được.
      await this.authorization.authorize(
        StaffPolicy,
        'grantApprovals',
        current,
      );
      const target = await this.findTarget(tx, current, staffId);
      if (target.role === 'owner') {
        throw new ConflictException('Chủ đã có mọi quyền duyệt');
      }
      let changed: boolean;
      if (granted) {
        if (!target.isActive) {
          throw new ConflictException(
            'Tài khoản đang khoá, mở khoá rồi mới cấp quyền',
          );
        }
        const { rowCount } = await tx.query(
          `INSERT INTO staff_permissions (staff_id, hotel_id, permission, granted_by)
           VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
          [staffId, actor.hotelId, permission, actor.id],
        );
        changed = rowCount === 1;
        // Ném lỗi thì transaction gỡ quyền vừa thêm. Quyền đã có từ trước thì không đòi.
        if (changed) await this.assertPasswordByOwner(tx, staffId);
      } else {
        const { rowCount } = await tx.query(
          'DELETE FROM staff_permissions WHERE staff_id = $1 AND permission = $2',
          [staffId, permission],
        );
        changed = rowCount === 1;
      }
      if (changed) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: granted
            ? 'staff.permission_granted'
            : 'staff.permission_revoked',
          target: { type: 'staff', id: staffId },
          details: { permission },
        });
      }
      const { rows } = await tx.query<StaffAccount>(
        `SELECT ${ACCOUNT} FROM staff WHERE id = $1`,
        [staffId],
      );
      return rows[0];
    });
  }

  /**
   * Cấp mật khẩu tạm mới, gỡ tạm khoá và đăng xuất mọi máy. Người đặt lại biết mật khẩu tạm
   * nên đăng nhập thay được: không phải Chủ thì thu mọi quyền duyệt của tài khoản đó, để
   * Quản lý không mượn được quyền Chủ chỉ cấp cho người kia.
   */
  async resetPassword(
    actor: StaffUser,
    staffId: string,
  ): Promise<{ temporaryPassword: string }> {
    const temporaryPassword = newTemporaryPassword();
    const passwordHash = await this.passwords.hash(temporaryPassword);
    await this.db.transaction(async (tx) => {
      const current = await this.lockActor(tx, actor, staffId);
      await this.findTarget(tx, current, staffId);
      // Theo vai trò đọc lại dưới khoá, không theo `actor`: Chủ vừa bị hạ quyền vẫn bị thu.
      const permissionsRevoked =
        current.role === 'owner'
          ? []
          : await this.revokeAllPermissions(tx, staffId);
      await this.setTemporaryPassword(
        tx,
        staffId,
        passwordHash,
        current.role === 'owner',
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'staff.password_reset',
        target: { type: 'staff', id: staffId },
        ...(permissionsRevoked.length > 0 && {
          details: { permissionsRevoked: permissionsRevoked.join(',') },
        }),
      });
    });
    return { temporaryPassword };
  }

  async revokeSessions(
    actor: StaffUser,
    staffId: string,
  ): Promise<{ revoked: number }> {
    return this.db.transaction(async (tx) => {
      const current = await this.lockActor(tx, actor, staffId);
      await this.findTarget(tx, current, staffId);
      const revoked = await this.sessions.revokeAll(tx, staffId);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'staff.sessions_revoked',
        target: { type: 'staff', id: staffId },
        details: { revoked },
      });
      return { revoked };
    });
  }

  /**
   * Chỉ dùng từ lệnh `npm run staff:owner` trên máy chủ, không mở ra HTTP.
   * Tạo chủ khách sạn đầu tiên, hoặc cấp lại mật khẩu khi chính chủ quên.
   */
  async provisionOwner(
    input: ProvisionOwner,
  ): Promise<{ temporaryPassword: string; created: boolean }> {
    const temporaryPassword = newTemporaryPassword();
    const passwordHash = await this.passwords.hash(temporaryPassword);
    const created = await this.db.transaction(async (tx) => {
      let codeAssigned = false;
      if (input.hotelId) {
        const assigned = await tx.query(
          'UPDATE hotels SET code = $2 WHERE id = $1 AND code IS NULL',
          [input.hotelId, input.hotelCode],
        );
        codeAssigned = assigned.rowCount === 1;
      }
      const hotels = await tx.query<{ id: string }>(
        'SELECT id FROM hotels WHERE code = $1 AND ($2::uuid IS NULL OR id = $2)',
        [input.hotelCode, input.hotelId ?? null],
      );
      const hotelId = hotels.rows[0]?.id;
      if (!hotelId) {
        throw new NotFoundException('Không có khách sạn mang mã này');
      }

      const staff = await tx.query<{
        id: string;
        role: StaffRole;
        isActive: boolean;
      }>(
        'SELECT id, role, is_active AS "isActive" FROM staff WHERE hotel_id = $1 AND code = $2 FOR UPDATE',
        [hotelId, input.staffCode],
      );
      const existing = staff.rows[0];
      if (existing && existing.role !== 'owner') {
        throw new ConflictException('Mã này thuộc nhân viên không phải chủ');
      }
      let staffId = existing?.id;
      if (existing) {
        await tx.query('UPDATE staff SET is_active = true WHERE id = $1', [
          existing.id,
        ]);
        await this.setTemporaryPassword(tx, existing.id, passwordHash, true);
      } else {
        const inserted = await tx.query<{ id: string }>(
          `INSERT INTO staff (hotel_id, code, display_name, role, password_hash,
             password_by_owner)
           VALUES ($1, $2, $3, 'owner', $4, true) RETURNING id`,
          [hotelId, input.staffCode, input.displayName, passwordHash],
        );
        staffId = inserted.rows[0].id;
      }
      await this.audit.record(tx, {
        hotelId,
        actorId: null,
        action: existing ? 'staff.password_reset' : 'staff.created',
        target: { type: 'staff', id: staffId },
        details: {
          source: 'server_command',
          ...(existing && !existing.isActive && { isActive: true }),
          ...(codeAssigned && { hotelCodeAssigned: input.hotelCode }),
        },
      });
      return !existing;
    });
    return { temporaryPassword, created };
  }

  private authorizeRole(actor: StaffUser, role: StaffRole) {
    return this.authorization.authorize(StaffPolicy, 'manageRole', actor, role);
  }

  /**
   * Gọi đầu transaction. Khoá người thao tác (và người bị thao tác) rồi đọc lại vai trò và
   * quyền duyệt: người vừa bị khoá, hạ quyền hay thu quyền không hoàn tất được thao tác
   * đang dở.
   * Khoá theo thứ tự id để hai người sửa nhau cùng lúc không deadlock. `NO KEY`: vẫn loại trừ
   * `lockActor` dùng chung (`FOR SHARE`), nhưng không chặn khoá ngoại của nhật ký, đơn, tiền.
   * Chặn thì deadlock: thao tác đơn đang giữ booking chờ ghi nhật ký, mà ở đây lại chờ người
   * ghi tiền đang chờ chính booking đó.
   */
  private async lockActor(
    tx: pg.ClientBase,
    actor: StaffUser,
    targetId: string = actor.id,
  ): Promise<StaffUser> {
    await tx.query(
      `SELECT id FROM staff WHERE hotel_id = $1 AND id = ANY($2::uuid[])
       ORDER BY id FOR NO KEY UPDATE`,
      [actor.hotelId, [actor.id, targetId]],
    );
    // clock_timestamp() chứ không phải now(): now() đứng yên từ đầu transaction, phiên hết
    // hạn trong lúc chờ khoá ở trên sẽ lọt.
    // Đọc lại cả quyền duyệt: mọi chỗ cấp, thu đều qua hàm này nên không ai xen vào được.
    const { rows } = await tx.query<{
      role: StaffRole;
      permissions: StaffPermission[];
    }>(
      `SELECT s.role,
         ARRAY(SELECT sp.permission FROM staff_permissions sp
               WHERE sp.staff_id = s.id ORDER BY sp.permission) AS permissions
       FROM staff s JOIN staff_sessions ss ON ss.staff_id = s.id
       WHERE s.id = $1 AND s.is_active AND ss.id = $2 AND ss.revoked_at IS NULL
         AND ss.expires_at > clock_timestamp()`,
      [actor.id, actor.sessionId],
    );
    if (!rows[0]) {
      throw new UnauthorizedException('Phiên đăng nhập không hợp lệ');
    }
    return { ...actor, role: rows[0].role, permissions: rows[0].permissions };
  }

  /** Dòng đã được lockActor khoá. Người của khách sạn khác coi như không tồn tại. */
  private async findTarget(
    tx: pg.ClientBase,
    actor: StaffUser,
    staffId: string,
  ): Promise<StaffAccount> {
    const { rows } = await tx.query<StaffAccount>(
      `SELECT ${ACCOUNT} FROM staff WHERE id = $1 AND hotel_id = $2`,
      [staffId, actor.hotelId],
    );
    if (!rows[0]) throw new NotFoundException('Không tìm thấy nhân viên');
    // Không tự khoá mình, tự hạ quyền hay bỏ qua bước nhập mật khẩu cũ.
    if (rows[0].id === actor.id) {
      throw new ForbiddenException('Không thể tự sửa tài khoản của mình ở đây');
    }
    await this.authorizeRole(actor, rows[0].role);
    return rows[0];
  }

  /** Trả về các quyền vừa thu, để ghi vào nhật ký của thao tác gây ra. */
  private async revokeAllPermissions(
    tx: pg.ClientBase,
    staffId: string,
  ): Promise<StaffPermission[]> {
    const { rows } = await tx.query<{ permission: StaffPermission }>(
      `DELETE FROM staff_permissions WHERE staff_id = $1 RETURNING permission`,
      [staffId],
    );
    return rows.map((row) => row.permission).sort();
  }

  private async assertPasswordByOwner(
    tx: pg.ClientBase,
    staffId: string,
  ): Promise<void> {
    const { rows } = await tx.query<{ byOwner: boolean }>(
      'SELECT password_by_owner AS "byOwner" FROM staff WHERE id = $1',
      [staffId],
    );
    if (!rows[0]?.byOwner) {
      throw new ConflictException({
        statusCode: 409,
        message:
          'Chủ cần đặt lại mật khẩu của nhân viên này trước khi cấp quyền hoặc đổi vai trò, ' +
          'vì người khác có thể đang biết mật khẩu.',
        errorCode: 'owner_password_reset_required',
      });
    }
  }

  private async setTemporaryPassword(
    tx: pg.ClientBase,
    staffId: string,
    passwordHash: string,
    byOwner: boolean,
  ): Promise<void> {
    await tx.query(
      `UPDATE staff SET password_hash = $2, must_change_password = true,
         password_by_owner = $3
       WHERE id = $1`,
      [staffId, passwordHash, byOwner],
    );
    // Gỡ mọi tạm khoá vì sai mật khẩu. Dòng 'account' sau cùng, cùng thứ tự với
    // `staff_login_try` (chạy song song được) để không deadlock.
    await tx.query(
      `DELETE FROM staff_login_counters WHERE staff_id = $1 AND source <> 'account'`,
      [staffId],
    );
    await tx.query(
      `DELETE FROM staff_login_counters WHERE staff_id = $1 AND source = 'account'`,
      [staffId],
    );
    await this.sessions.revokeAll(tx, staffId);
  }
}
