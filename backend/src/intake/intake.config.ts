import { createHash } from 'node:crypto';

export const INTAKE_ACCOUNT = Symbol('IntakeAccount');
/** boolean: `INTAKE_IMAP_*` điền dở hoặc sai (khác với để trống). */
export const INTAKE_MISCONFIGURED = Symbol('IntakeMisconfigured');

export interface IntakeAccount {
  /** Địa chỉ hộp thư hệ thống, không có dấu cộng. Cũng là gốc của địa chỉ `+MÃ`. */
  user: string;
  password: string;
}

/** `inbound_mailboxes.account_key`: không lưu địa chỉ hộp thư. */
export function mailboxKey(user: string): string {
  return createHash('sha256').update(`${user}\nINBOX`).digest('hex');
}

/**
 * `INTAKE_IMAP_USER`, `INTAKE_IMAP_PASSWORD` (mật khẩu ứng dụng Gmail). Trống cả hai là chưa
 * dùng; sai thì tắt đọc thư và báo trong `problem`, máy chủ vẫn chạy. Không in giá trị ra.
 */
export function readIntakeAccount(env: NodeJS.ProcessEnv = process.env): {
  account: IntakeAccount | null;
  problem?: string;
} {
  const user = env.INTAKE_IMAP_USER?.trim().toLowerCase() ?? '';
  // Google hiện mật khẩu ứng dụng thành 4 cụm cách nhau; dấu cách không thuộc mật khẩu.
  const password = env.INTAKE_IMAP_PASSWORD?.replace(/\s+/g, '') ?? '';
  if (!user && !password) return { account: null };
  if (!user || !password) {
    return {
      account: null,
      problem:
        'Can du INTAKE_IMAP_USER va INTAKE_IMAP_PASSWORD: tat doc hop thu',
    };
  }
  if (!/^[^\s@+]+@[^\s@+]+$/.test(user)) {
    return {
      account: null,
      problem:
        'INTAKE_IMAP_USER phai la dia chi email, khong co dau cong: tat doc hop thu',
    };
  }
  return { account: { user, password } };
}
