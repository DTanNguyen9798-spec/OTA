import { ForbiddenException } from '@nestjs/common';

/**
 * Điểm mở rộng cho máy đã bị chặn vì không đến (`guest-no-show.ts`): thay vì chặn hẳn,
 * sau này có thể cho giữ chỗ nếu khách đặt cọc hoặc nhập OTP. Chưa chốt dùng cách nào,
 * số tiền cọc bao nhiêu, cọc về đâu: để chủ dự án quyết. Mặc định TẮT (`off`): máy bị
 * chặn vẫn nhận `403 booking_restricted` y như trước, không đọc header nào thêm.
 *
 * Hiện chỉ có nhà cung cấp giả `fake`: không gửi OTP, không thu tiền, chỉ để thử luồng
 * ở máy dev. `fake` chỉ nhận khi NODE_ENV là `development` hoặc `test`; khác hoặc thiếu
 * thì backend không khởi động.
 *
 * Trước khi cắm nhà cung cấp thật, PHẢI làm:
 * 1. Tách bước kiểm bằng chứng khỏi bước tiêu bằng chứng: tiêu (đánh dấu đã dùng, gắn
 *    với đơn giữ chỗ) ghi trong CÙNG transaction tạo chỗ giữ, idempotent (gửi lại cùng
 *    bằng chứng cho đúng chỗ đó không tiêu hai lần, không dùng lại cho chỗ khác).
 * 2. Không gọi mạng chậm khi đang giữ khoá (`hold` gọi `verify` trong transaction có
 *    advisory lock theo máy): xác thực với bên ngoài trước, ở đây chỉ tra kết quả.
 */
export const VERIFICATION_MODES = ['off', 'deposit', 'otp'] as const;
export type VerificationMode = (typeof VERIFICATION_MODES)[number];

export const VERIFICATION_PROVIDERS = ['fake'] as const;
export type VerificationProviderName = (typeof VERIFICATION_PROVIDERS)[number];

/** Header app gửi kèm `POST /public/holds` sau khi khách đã cọc hoặc nhập OTP. */
export const VERIFICATION_HEADER = 'x-guest-verification';

/** Trần kỹ thuật cho bằng chứng trong header, không phải quy định. */
const MAX_PROOF_LENGTH = 512;

export interface VerificationRequest {
  mode: Exclude<VerificationMode, 'off'>;
  /** Bản băm mã máy. Không có tên hay số điện thoại khách. */
  device: Buffer;
  hotelId: string;
  /** Chỉ có khi `mode` = `deposit`. */
  amountVnd?: number;
  proof: string;
}

/**
 * Nhà cung cấp thật (cổng thanh toán, SMS/Zalo OTP) sau này cài interface này. Trả
 * `true` khi bằng chứng hợp lệ. Lỗi mạng thì ném lỗi, không coi là hợp lệ.
 */
export interface VerificationProvider {
  verify(request: VerificationRequest): Promise<boolean>;
}

/** Bằng chứng duy nhất `fake` chấp nhận. Không gửi, không thu gì. */
export const FAKE_VERIFICATION_PROOF = 'fake-ok';

export class FakeVerificationProvider implements VerificationProvider {
  verify(request: VerificationRequest): Promise<boolean> {
    return Promise.resolve(request.proof === FAKE_VERIFICATION_PROOF);
  }
}

export type GuestVerification =
  | { mode: 'off' }
  | {
      mode: 'otp';
      provider: VerificationProvider;
    }
  | {
      mode: 'deposit';
      amountVnd: number;
      provider: VerificationProvider;
    };

/** Sai dạng thì báo lỗi lúc khởi động, không lặng lẽ tắt hay bật. */
export function readGuestVerification(
  env: NodeJS.ProcessEnv,
): GuestVerification {
  const mode = env.GUEST_VERIFICATION_MODE?.trim() || 'off';
  if (!(VERIFICATION_MODES as readonly string[]).includes(mode)) {
    throw new Error(
      `GUEST_VERIFICATION_MODE chỉ nhận ${VERIFICATION_MODES.join(', ')}`,
    );
  }
  if (mode === 'off') return { mode: 'off' };

  const name = env.GUEST_VERIFICATION_PROVIDER?.trim();
  if (!name || !(VERIFICATION_PROVIDERS as readonly string[]).includes(name)) {
    throw new Error(
      `GUEST_VERIFICATION_PROVIDER chỉ nhận ${VERIFICATION_PROVIDERS.join(', ')}`,
    );
  }
  const nodeEnv = env.NODE_ENV?.trim();
  if (name === 'fake' && nodeEnv !== 'development' && nodeEnv !== 'test') {
    // fake nhận bằng chứng giả: ở bản thật thì ai cũng qua được, như không chặn.
    // Chỉ cho khi NODE_ENV ghi rõ development/test; thiếu NODE_ENV cũng từ chối.
    throw new Error(
      'GUEST_VERIFICATION_PROVIDER=fake chỉ dùng được khi NODE_ENV=development hoặc test',
    );
  }
  const provider = new FakeVerificationProvider();
  if (mode === 'otp') return { mode, provider };

  // Không có số mặc định: chủ dự án tự đặt số tiền cọc.
  const raw = env.GUEST_DEPOSIT_VND?.trim() ?? '';
  const amountVnd = Number(raw);
  if (!/^\d+$/.test(raw) || amountVnd < 1 || amountVnd > 100_000_000) {
    throw new Error(
      'GUEST_DEPOSIT_VND phải là số nguyên từ 1 đến 100000000 khi bật cọc',
    );
  }
  return { mode: 'deposit', amountVnd, provider };
}

/** Lấy bằng chứng từ header; thiếu, rỗng hoặc quá dài thì coi như không có. */
export function readProof(header: unknown): string | undefined {
  if (typeof header !== 'string') return undefined;
  const proof = header.trim();
  if (!proof || proof.length > MAX_PROOF_LENGTH) return undefined;
  return proof;
}

/**
 * Máy bị chặn mà đang bật cọc/OTP. Không nói lý do hay số lần, chỉ nói cần gì để đặt.
 */
export const verificationRequired = (
  verification: Exclude<GuestVerification, { mode: 'off' }>,
) =>
  new ForbiddenException({
    statusCode: 403,
    message:
      verification.mode === 'deposit'
        ? 'Để đặt phòng trên app, bạn vui lòng đặt cọc trước.'
        : 'Để đặt phòng trên app, bạn vui lòng xác thực bằng mã OTP.',
    errorCode: 'verification_required',
    verification:
      verification.mode === 'deposit'
        ? { kind: 'deposit', amountVnd: verification.amountVnd }
        : { kind: 'otp' },
  });
