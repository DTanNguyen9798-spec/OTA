import {
  BadRequestException,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { loginSource } from './login-source.js';
import { SessionService } from './session.service.js';
import type { ChangePassword, Login } from './staff.schemas.js';
import type { StaffRole, StaffUser } from './staff.types.js';

/** Sai tối đa cho một tài khoản từ MỘT địa chỉ mạng trong LOCK_MINUTES (câu 76). */
export const MAX_ATTEMPTS = 5;
/** Trần chung của một tài khoản, cộng mọi địa chỉ: chặn dò mật khẩu từ nhiều máy. */
export const MAX_ACCOUNT_ATTEMPTS = 30;
export const LOCK_MINUTES = 15;

// Một câu cho mọi lý do, để người lạ không dò được mã nào có thật hay đang bị khoá.
const LOGIN_FAILED = `Sai thông tin đăng nhập, hoặc tài khoản tạm khoá do nhập sai ${MAX_ATTEMPTS} lần. Thử lại sau ${LOCK_MINUTES} phút hoặc nhờ quản lý.`;

interface Attempt {
  id: string;
  hotelId: string;
  passwordHash: string;
  /** Lần thử này chạm ngưỡng: sai là khoá. */
  isLast: boolean;
}

export interface LoginResult {
  token: string;
  expiresAt: Date;
  staff: {
    id: string;
    code: string;
    displayName: string;
    role: StaffRole;
    mustChangePassword: boolean;
  };
}

@Injectable()
export class AuthService {
  constructor(
    private readonly db: DatabaseService,
    private readonly passwords: PasswordHasher,
    private readonly sessions: SessionService,
    private readonly audit: AuditService,
  ) {}

  /** `ip`: địa chỉ người gọi (`req.ip`), sau reverse proxy cần đặt `TRUST_PROXY`. */
  async login(input: Login, ip: string | undefined): Promise<LoginResult> {
    const [found] = await this.db.query<{ id: string }>(
      `SELECT s.id FROM staff s JOIN hotels h ON h.id = s.hotel_id
       WHERE h.code = $1 AND s.code = $2`,
      [input.hotelCode, input.staffCode],
    );
    const attempt = await this.checkPassword(found?.id, input.password, ip);
    if (!attempt) throw new UnauthorizedException(LOGIN_FAILED);

    const result = await this.db.transaction(async (tx) => {
      // So lại hash: mật khẩu có thể vừa bị đặt lại, hoặc tài khoản vừa bị khoá.
      const { rows } = await tx.query<LoginResult['staff']>(
        `SELECT id, code, display_name AS "displayName", role,
           must_change_password AS "mustChangePassword"
         FROM staff WHERE id = $1 AND is_active AND password_hash = $2
         FOR NO KEY UPDATE`,
        [attempt.id, attempt.passwordHash],
      );
      if (!rows[0]) return null;
      await this.clearAttempts(tx, attempt.id, ip);
      const session = await this.sessions.open(tx, attempt.id);
      await this.audit.record(tx, {
        hotelId: attempt.hotelId,
        actorId: attempt.id,
        action: 'auth.login',
      });
      return { ...session, staff: rows[0] };
    });
    if (!result) throw new UnauthorizedException(LOGIN_FAILED);
    return result;
  }

  async logout(user: StaffUser): Promise<void> {
    await this.db.transaction(async (tx) => {
      if (!(await this.sessions.revoke(tx, user.sessionId))) return;
      await this.audit.record(tx, {
        hotelId: user.hotelId,
        actorId: user.id,
        action: 'auth.logout',
      });
    });
  }

  /** Giữ phiên đang dùng, đăng xuất các máy khác. */
  async changePassword(
    user: StaffUser,
    input: ChangePassword,
    ip: string | undefined,
  ): Promise<void> {
    if (input.newPassword === input.currentPassword) {
      throw new BadRequestException('Mật khẩu mới phải khác mật khẩu cũ');
    }
    if (input.newPassword.toUpperCase().includes(user.code)) {
      throw new BadRequestException('Mật khẩu không được chứa mã nhân viên');
    }
    const wrongPassword = () =>
      new BadRequestException(
        `Mật khẩu hiện tại không đúng, hoặc đã nhập sai ${MAX_ATTEMPTS} lần và phải chờ ${LOCK_MINUTES} phút`,
      );
    const attempt = await this.checkPassword(
      user.id,
      input.currentPassword,
      ip,
      user.id,
    );
    if (!attempt) throw wrongPassword();

    const newHash = await this.passwords.hash(input.newPassword);
    const changed = await this.db.transaction(async (tx) => {
      const { rowCount } = await tx.query(
        `UPDATE staff SET password_hash = $3, must_change_password = false
         WHERE id = $1 AND is_active AND password_hash = $2`,
        [attempt.id, attempt.passwordHash, newHash],
      );
      if (!rowCount) return false;
      await this.clearAttempts(tx, attempt.id, ip);
      await this.sessions.revokeAll(tx, user.id, user.sessionId);
      await this.audit.record(tx, {
        hotelId: user.hotelId,
        actorId: user.id,
        action: 'auth.password_changed',
      });
      return true;
    });
    if (!changed) throw wrongPassword();
  }

  /**
   * Trừ lượt thử TRƯỚC khi so mật khẩu: gửi 100 yêu cầu cùng lúc cũng chỉ thử được 5 lần.
   * Đếm theo cặp tài khoản và địa chỉ mạng, kèm trần chung của tài khoản: người ngoài gõ sai
   * không khoá được máy quầy. Nơi gọi phải gọi `clearAttempts` khi thành công.
   * `actorId`: người đang đăng nhập mà đổi mật khẩu; bỏ trống khi là đăng nhập.
   */
  private async checkPassword(
    staffId: string | undefined,
    password: string,
    ip: string | undefined,
    actorId: string | null = null,
  ): Promise<Attempt | null> {
    const [attempt] = staffId
      ? await this.db.query<Attempt>(
          `SELECT id, hotel_id AS "hotelId", password_hash AS "passwordHash",
             is_last AS "isLast"
           FROM staff_login_try($1, $2, $3, $4, $5)`,
          [
            staffId,
            loginSource(staffId, ip),
            MAX_ATTEMPTS,
            MAX_ACCOUNT_ATTEMPTS,
            LOCK_MINUTES,
          ],
        )
      : [];
    // Không có tài khoản thì vẫn so với một hash giả, để bù phần băm
    // (~0,3 giây). Chênh vài mili giây ghi database còn lại đã có giới hạn số lần thử che.
    const valid = await this.passwords.verify(password, attempt?.passwordHash);
    if (!attempt) return null;
    if (valid) return attempt;
    await this.db.transaction((tx) =>
      this.audit.record(tx, {
        hotelId: attempt.hotelId,
        actorId,
        action: attempt.isLast
          ? 'auth.locked'
          : actorId
            ? 'auth.password_change_failed'
            : 'auth.login_failed',
        target: { type: 'staff', id: attempt.id },
      }),
    );
    return null;
  }

  private async clearAttempts(
    tx: pg.ClientBase,
    staffId: string,
    ip: string | undefined,
  ): Promise<void> {
    await tx.query('SELECT staff_login_ok($1, $2)', [
      staffId,
      loginSource(staffId, ip),
    ]);
  }
}
