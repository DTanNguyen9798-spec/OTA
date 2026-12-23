import { createHash } from 'node:crypto';
import {
  ForbiddenException,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import type pg from 'pg';
import type { DatabaseService } from '../database/database.service.js';
import {
  bookingRestricted,
  NO_SHOW_COUNT,
  type NoShowLimit,
  readInt,
} from './guest-no-show.js';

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
 * Luồng (đã sẵn cho nhà cung cấp thật):
 * 1. Kiểm (`GuestVerifier.check`): TRƯỚC khi mở transaction giữ chỗ, ngoài mọi khoá.
 *    Chỉ gọi nhà cung cấp khi máy gửi bằng chứng và đang bị chặn; mỗi lần gọi tính một
 *    lần thử, quá số lần trong cửa sổ thì không gọi nữa, coi như sai. Nhà cung cấp lỗi
 *    thì trả lại lần thử đó, trong trần lỗi riêng (`AttemptLimit.maxProviderErrors`).
 * 2. Tiêu (`GuestVerifier.consume`): trong CÙNG transaction tạo chỗ giữ, ghi mã tham
 *    chiếu (bản băm) gắn với chỗ giữ mới. Mã tham chiếu đã gắn với chỗ khác thì từ chối,
 *    transaction huỷ cả. Gửi lại đúng chỗ đang giữ thì `hold` trả lại chỗ cũ trước khi
 *    tới bước tiêu, nên không tiêu hai lần.
 * 3. Dùng lại cọc (`GuestVerifier.move`): bằng chứng CỌC đã gắn với chỗ giữ của cùng máy,
 *    cùng khách sạn mà chỗ đó đã `expired` (hết 10 phút, khách nhả, hoặc `hold` vừa nhả để
 *    đổi chỗ trong cùng transaction) thì chuyển sang chỗ giữ mới. Một bằng chứng luôn chỉ
 *    gắn với một chỗ, nên không bao giờ nuôi hai chỗ giữ còn sống hay đơn đã xác nhận.
 */
export const VERIFICATION_MODES = ['off', 'deposit', 'otp'] as const;
export type VerificationMode = (typeof VERIFICATION_MODES)[number];

export const VERIFICATION_PROVIDERS = ['fake'] as const;
export type VerificationProviderName = (typeof VERIFICATION_PROVIDERS)[number];

/** Header app gửi kèm `POST /public/holds` sau khi khách đã cọc hoặc nhập OTP. */
export const VERIFICATION_HEADER = 'x-guest-verification';

/** Trần kỹ thuật cho bằng chứng trong header, không phải quy định. */
const MAX_PROOF_LENGTH = 512;

/**
 * Số lần thử bằng chứng mỗi máy trong một cửa sổ. Số mặc định là số tự chọn, chủ dự án
 * chưa chốt. Chỉnh bằng `GUEST_VERIFICATION_MAX_ATTEMPTS`,
 * `GUEST_VERIFICATION_WINDOW_MINUTES` và `GUEST_VERIFICATION_MAX_PROVIDER_ERRORS`.
 *
 * `maxProviderErrors`: trần RIÊNG cho lỗi phía nhà cung cấp (lỗi mạng, timeout, 503).
 * Lỗi như vậy không tính vào `max` (sự cố ngắn không khoá khách), nhưng chỉ tối đa
 * `maxProviderErrors` lần trong cửa sổ; quá trần thì lỗi lại tính như một lần thử. Nên mỗi
 * máy gọi nhà cung cấp tối đa `max + maxProviderErrors` lần mỗi cửa sổ, cố tình gây lỗi
 * cũng không thử vô hạn được. `0`: lỗi luôn tính như một lần thử.
 */
export interface AttemptLimit {
  max: number;
  windowMinutes: number;
  maxProviderErrors: number;
}
export const DEFAULT_ATTEMPT_LIMIT: AttemptLimit = {
  max: 5,
  windowMinutes: 60,
  maxProviderErrors: 10,
};
/** Trần cửa sổ: 7 ngày. */
export const MAX_ATTEMPT_WINDOW_MINUTES = 7 * 24 * 60;

export interface VerificationRequest {
  mode: Exclude<VerificationMode, 'off'>;
  /** Bản băm mã máy. Không có tên hay số điện thoại khách. */
  device: Buffer;
  hotelId: string;
  /** Chỉ có khi `mode` = `deposit`. */
  amountVnd?: number;
  proof: string;
  /**
   * Huỷ khi quá hạn chờ (`PROVIDER_TIMEOUT_MS`). Nhà cung cấp thật nên truyền vào lời gọi
   * mạng; không truyền thì kết quả về muộn vẫn bị bỏ qua.
   */
  signal: AbortSignal;
}

/**
 * Hạn chờ nhà cung cấp mỗi lần kiểm. Quá hạn thì coi như nhà cung cấp lỗi (`503`, trả lại
 * lần thử trong trần lỗi), không bao giờ coi là hợp lệ. Số tự chọn, chủ dự án chưa chốt.
 */
export const PROVIDER_TIMEOUT_MS = 10_000;

/**
 * Kết quả kiểm. `reference`: mã tham chiếu ỔN ĐỊNH của bằng chứng (mã giao dịch cọc,
 * mã phiên OTP): cùng một lần cọc/OTP luôn ra cùng mã, để database chặn dùng lại.
 */
export type VerificationCheck =
  { valid: true; reference: string } | { valid: false };

/**
 * Nhà cung cấp thật (cổng thanh toán, SMS/Zalo OTP) sau này cài interface này. Chỉ KIỂM,
 * không đánh dấu đã dùng ở phía mình (việc đó ở `consume`). Bằng chứng phải gắn với đúng
 * máy (`device`) và khách sạn. Lỗi mạng thì ném lỗi, không coi là hợp lệ. Bằng chứng sai,
 * không tồn tại, sai dạng (kể cả nhà cung cấp trả 4xx vì bằng chứng) thì trả
 * `{ valid: false }`, KHÔNG ném: lỗi ném ra không tính vào số lần thử (chỉ vào trần lỗi).
 * Việc kiểm phải kiểm lại được nhiều lần.
 */
export interface VerificationProvider {
  check(request: VerificationRequest): Promise<VerificationCheck>;
}

/**
 * Bằng chứng `fake` chấp nhận: `fake-ok`, hoặc `fake-ok-<chữ, số, -, _>` để có nhiều bằng
 * chứng khác nhau (mỗi bằng chứng chỉ dùng cho một chỗ giữ). Không gửi, không thu gì.
 * `fake-loi` hoặc `fake-loi-<...>`: giả nhà cung cấp lỗi (như timeout), để thử luồng 503.
 */
export const FAKE_VERIFICATION_PROOF = 'fake-ok';
const FAKE_PROOF_PATTERN = /^fake-ok(-[\w-]{1,64})?$/;
const FAKE_ERROR_PATTERN = /^fake-loi(-[\w-]{1,64})?$/;

export class FakeVerificationProvider implements VerificationProvider {
  check(request: VerificationRequest): Promise<VerificationCheck> {
    if (FAKE_ERROR_PATTERN.test(request.proof)) {
      return Promise.reject(new Error('fake: giả nhà cung cấp lỗi'));
    }
    return Promise.resolve(
      FAKE_PROOF_PATTERN.test(request.proof)
        ? { valid: true, reference: request.proof }
        : { valid: false },
    );
  }
}

export type GuestVerification =
  | { mode: 'off' }
  | {
      mode: 'otp';
      providerName: VerificationProviderName;
      provider: VerificationProvider;
      attempts: AttemptLimit;
    }
  | {
      mode: 'deposit';
      amountVnd: number;
      providerName: VerificationProviderName;
      provider: VerificationProvider;
      attempts: AttemptLimit;
    };

type Enabled = Exclude<GuestVerification, { mode: 'off' }>;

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
  const providerName = name as VerificationProviderName;
  const nodeEnv = env.NODE_ENV?.trim();
  if (name === 'fake' && nodeEnv !== 'development' && nodeEnv !== 'test') {
    // fake nhận bằng chứng giả: ở bản thật thì ai cũng qua được, như không chặn.
    // Chỉ cho khi NODE_ENV ghi rõ development/test; thiếu NODE_ENV cũng từ chối.
    throw new Error(
      'GUEST_VERIFICATION_PROVIDER=fake chỉ dùng được khi NODE_ENV=development hoặc test',
    );
  }
  const provider = new FakeVerificationProvider();
  const attempts: AttemptLimit = {
    max: readInt(
      env,
      'GUEST_VERIFICATION_MAX_ATTEMPTS',
      DEFAULT_ATTEMPT_LIMIT.max,
      1,
      1000,
    ),
    windowMinutes: readInt(
      env,
      'GUEST_VERIFICATION_WINDOW_MINUTES',
      DEFAULT_ATTEMPT_LIMIT.windowMinutes,
      1,
      MAX_ATTEMPT_WINDOW_MINUTES,
    ),
    maxProviderErrors: readInt(
      env,
      'GUEST_VERIFICATION_MAX_PROVIDER_ERRORS',
      DEFAULT_ATTEMPT_LIMIT.maxProviderErrors,
      0,
      1000,
    ),
  };
  if (mode === 'otp') return { mode, providerName, provider, attempts };

  // Không có số mặc định: chủ dự án tự đặt số tiền cọc.
  const raw = env.GUEST_DEPOSIT_VND?.trim() ?? '';
  const amountVnd = Number(raw);
  if (!/^\d+$/.test(raw) || amountVnd < 1 || amountVnd > 100_000_000) {
    throw new Error(
      'GUEST_DEPOSIT_VND phải là số nguyên từ 1 đến 100000000 khi bật cọc',
    );
  }
  return { mode: 'deposit', amountVnd, providerName, provider, attempts };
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
 * Quá số lần thử cũng trả lỗi này: không cho đoán còn mấy lần.
 */
export const verificationRequired = (verification: Enabled) =>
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

/** Nhà cung cấp lỗi hoặc không trả lời. App gửi lại cùng bằng chứng được. */
export const verificationUnavailable = () =>
  new ServiceUnavailableException({
    statusCode: 503,
    message: 'Chưa kiểm được xác thực, bạn vui lòng thử lại',
    errorCode: 'verification_unavailable',
  });

/** Tên và mã lỗi để ghi log: chỉ nhận chuỗi ngắn đúng dạng, không có dãy số dài. */
function errorCode(error: unknown): string {
  if (!(error instanceof Error)) return 'không rõ';
  const { name, code } = error as Error & { code?: unknown };
  const parts = [name, code].filter(
    (part): part is string =>
      typeof part === 'string' &&
      /^[A-Za-z][A-Za-z0-9_]{0,39}$/.test(part) &&
      !/[0-9]{6,}/.test(part.replace(/_/g, '')),
  );
  return parts.join(' ') || 'không rõ';
}

/** Kết quả bước kiểm, mang vào transaction giữ chỗ. */
export type ProofCheck =
  | { kind: 'none' }
  | { kind: 'passed'; provider: string; reference: Buffer }
  | { kind: 'failed' }
  | { kind: 'unavailable' };
export type PassedProof = Extract<ProofCheck, { kind: 'passed' }>;

const NONE: ProofCheck = { kind: 'none' };

/**
 * Giữ một lần thử TRƯỚC khi gọi nhà cung cấp (request song song cũng bị đếm), trả số lần
 * trong cửa sổ hiện tại (kể cả lần này) và mốc cửa sổ (dạng chữ, giữ đủ micro giây).
 * Cửa sổ mới thì đếm lại cả số lần lỗi.
 */
const COUNT_ATTEMPT = `
  INSERT INTO guest_verification_attempts AS a (device_hash, window_start, attempts)
  VALUES ($1, now(), 1)
  ON CONFLICT (device_hash) DO UPDATE SET
    window_start = CASE WHEN a.window_start <= now() - make_interval(mins => $2)
      THEN now() ELSE a.window_start END,
    attempts = CASE WHEN a.window_start <= now() - make_interval(mins => $2)
      THEN 1 ELSE least(a.attempts + 1, $3 + 1) END,
    provider_errors = CASE WHEN a.window_start <= now() - make_interval(mins => $2)
      THEN 0 ELSE a.provider_errors END
  RETURNING attempts, window_start::text AS "windowStart"`;

/**
 * Nhà cung cấp lỗi: trả lại lần thử vừa giữ và đếm một lần lỗi, chỉ khi còn trong trần
 * lỗi và vẫn cùng cửa sổ. Quá trần (hoặc cửa sổ đã đổi) thì không đổi gì: lần thử vẫn tính.
 */
const REFUND_ATTEMPT = `
  UPDATE guest_verification_attempts
  SET attempts = attempts - 1, provider_errors = provider_errors + 1
  WHERE device_hash = $1 AND window_start = $2::timestamptz
    AND attempts > 0 AND provider_errors < $3`;

/**
 * Lý do cọc cần hoàn (chủ dự án chốt): khách sạn huỷ chỗ thì hoàn đủ; khách tự huỷ thì
 * theo hạn huỷ đã chốt (14/12: huỷ tới hết giờ trả phòng khi chưa nhận phòng). Máy chủ chỉ
 * cho khách huỷ trong hạn đó, nên khách huỷ được là hoàn đủ (chưa có phí huỷ).
 */
export type DepositRefundReason = 'hotel_cancelled' | 'guest_cancelled';

/**
 * Đánh dấu cọc của đơn vừa huỷ là cần hoàn. CHỈ đánh dấu, không hoàn tiền thật. Gọi
 * trong CÙNG transaction, SAU khi đổi đơn sang `cancelled` (trigger đã nhả các lượt
 * `reserved` sang `cancelled`). Không phụ thuộc cấu hình cọc/OTP hiện tại: dựa vào dòng
 * đã tiêu.
 *
 * Không đánh dấu (để trống, chủ dự án chưa chốt hoặc không phải tiền):
 * - OTP và dòng cũ không có số tiền (`amount_vnd` NULL; database cũng chặn).
 * - Đơn có lượt đã chốt không đến (lượt `no_show` không bị nhả nên còn khác `cancelled`).
 * - Đơn chưa thật sự `cancelled` (chỗ giữ hết hạn hay khách nhả là `expired`: cọc nằm chờ
 *   dùng lại, xem `move`).
 * Gọi lại thì không đổi lý do đã ghi.
 */
export async function markDepositRefund(
  tx: pg.PoolClient,
  bookingId: string,
  reason: DepositRefundReason,
): Promise<void> {
  await tx.query(
    `UPDATE guest_verifications v
     SET refund_reason = $2, refund_marked_at = now()
     FROM bookings b
     WHERE v.booking_id = $1 AND b.id = v.booking_id AND b.status = 'cancelled'
       AND v.amount_vnd IS NOT NULL AND v.refund_reason IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM booking_rooms br
         WHERE br.booking_id = b.id AND br.status <> 'cancelled'
       )`,
    [bookingId, reason],
  );
}

export class GuestVerifier {
  private readonly logger = new Logger('GuestVerification');

  constructor(
    readonly config: GuestVerification,
    private readonly timeoutMs = PROVIDER_TIMEOUT_MS,
  ) {}

  /**
   * Bước kiểm, gọi NGOÀI transaction (gọi mạng chậm được ở đây). Không ném lỗi theo kết
   * quả: `hold` mới quyết, vì gửi lại đúng chỗ đang giữ thì không cần bằng chứng.
   */
  async check(
    db: DatabaseService,
    noShowLimit: NoShowLimit,
    device: Buffer,
    hotelId: string,
    proof: string | undefined,
  ): Promise<ProofCheck> {
    const config = this.config;
    if (config.mode === 'off' || proof === undefined) return NONE;
    if (noShowLimit.count === 0) return NONE;
    // Máy không bị chặn thì không gọi nhà cung cấp, không tính lần thử.
    const [{ n }] = await db.query<{ n: number }>(NO_SHOW_COUNT, [
      device,
      noShowLimit.days,
    ]);
    if (n < noShowLimit.count) return NONE;

    const [{ attempts, windowStart }] = await db.query<{
      attempts: number;
      windowStart: string;
    }>(COUNT_ATTEMPT, [
      device,
      config.attempts.windowMinutes,
      config.attempts.max,
    ]);
    if (attempts > config.attempts.max) return { kind: 'failed' };

    let result: VerificationCheck;
    const abort = new AbortController();
    let timer: NodeJS.Timeout | undefined;
    try {
      result = await Promise.race([
        config.provider.check({
          mode: config.mode,
          device,
          hotelId,
          amountVnd: config.mode === 'deposit' ? config.amountVnd : undefined,
          proof,
          signal: abort.signal,
        }),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => {
            const error = new Error(`quá ${this.timeoutMs} ms không trả lời`);
            error.name = 'TimeoutError';
            abort.abort(error);
            reject(error);
          }, this.timeoutMs);
        }),
      ]);
    } catch (error) {
      // Không ghi mã máy, bằng chứng hay message gốc (có thể chứa số điện thoại) vào log.
      this.logger.warn(
        `Nhà cung cấp ${config.providerName} lỗi: ${errorCode(error)}`,
      );
      // Lỗi phía nhà cung cấp không phải bằng chứng sai: trả lại lần thử (trong trần lỗi).
      await db.query(REFUND_ATTEMPT, [
        device,
        windowStart,
        config.attempts.maxProviderErrors,
      ]);
      return { kind: 'unavailable' };
    } finally {
      clearTimeout(timer);
    }
    if (!result.valid) return { kind: 'failed' };
    return {
      kind: 'passed',
      provider: config.providerName,
      reference: createHash('sha256').update(result.reference).digest(),
    };
  }

  /**
   * Trong transaction giữ chỗ, khi máy đang bị chặn: chỉ tra kết quả bước kiểm, không gọi
   * mạng. Không qua thì ném lỗi.
   */
  require(check: ProofCheck): PassedProof {
    const config = this.config;
    if (config.mode === 'off') throw bookingRestricted();
    if (check.kind === 'passed') return check;
    if (check.kind === 'unavailable') throw verificationUnavailable();
    throw verificationRequired(config);
  }

  /**
   * Tiêu bằng chứng: gắn với chỗ giữ mới, trong CÙNG transaction tạo chỗ giữ. Đã gắn với
   * chỗ khác (kể cả do request song song) thì chỉ nhận khi dùng lại được cọc (`move`),
   * không thì từ chối, transaction huỷ cả. Gọi SAU khi `hold` đã nhả mọi chỗ đang giữ của
   * máy (sang `expired`) trong cùng transaction.
   */
  async consume(
    tx: pg.PoolClient,
    proof: PassedProof,
    bookingId: string,
  ): Promise<void> {
    const config = this.config as Enabled;
    const amountVnd = config.mode === 'deposit' ? config.amountVnd : null;
    const { rowCount } = await tx.query(
      `INSERT INTO guest_verifications
         (provider, reference_hash, booking_id, amount_vnd)
       VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
      [proof.provider, proof.reference, bookingId, amountVnd],
    );
    if (rowCount !== 0) return;
    if (amountVnd !== null) {
      if (await this.move(tx, proof, bookingId, amountVnd)) return;
    }
    throw verificationRequired(config);
  }

  /**
   * Dùng lại cọc (chủ dự án chọn phương án A): chuyển bằng chứng đã tiêu sang chỗ giữ mới
   * khi chỗ giữ cũ hết hạn hoặc bị nhả (`expired`, trạng thái cuối, chưa từng xác nhận),
   * cùng máy, cùng khách sạn, và số cọc lúc tiêu vẫn đủ số cọc đang yêu cầu. Chỉ cọc, không
   * OTP. Chỗ cũ đã xác nhận, bị huỷ (`cancelled`) hay còn giữ thì không. Khoá dòng bằng
   * chứng (`FOR UPDATE`) nên hai chỗ giữ không cùng nhận một bằng chứng. Cọc của đơn bị
   * huỷ thì không dùng lại, chỉ đánh dấu cần hoàn (`markDepositRefund`).
   */
  private async move(
    tx: pg.PoolClient,
    proof: PassedProof,
    bookingId: string,
    amountVnd: number,
  ): Promise<boolean> {
    const { rows } = await tx.query<{ from: string }>(
      `SELECT v.booking_id AS "from"
       FROM guest_verifications v
       JOIN bookings old ON old.id = v.booking_id
       JOIN bookings new ON new.id = $3
       WHERE v.provider = $1 AND v.reference_hash = $2
         AND old.status = 'expired'
         AND old.device_hash = new.device_hash AND old.hotel_id = new.hotel_id
         AND new.status = 'held' AND new.id <> old.id
         AND v.amount_vnd >= $4
         -- Cọc đã đánh dấu cần hoàn thì không bao giờ dùng lại (thêm một lớp chặn: đơn
         -- bị huỷ đã không phải 'expired').
         AND v.refund_reason IS NULL
       FOR UPDATE OF v`,
      [proof.provider, proof.reference, bookingId, amountVnd],
    );
    if (rows.length === 0) return false;
    // Khoá xong mới đổi, điều kiện vẫn đúng: chỗ cũ `expired` không đổi trạng thái được.
    const moved = await tx.query(
      `UPDATE guest_verifications SET booking_id = $3
       WHERE provider = $1 AND reference_hash = $2 AND booking_id = $4`,
      [proof.provider, proof.reference, bookingId, rows[0].from],
    );
    if (moved.rowCount !== 1) return false;
    await tx.query(
      `INSERT INTO guest_verification_moves
         (provider, reference_hash, from_booking_id, to_booking_id)
       VALUES ($1, $2, $3, $4)`,
      [proof.provider, proof.reference, rows[0].from, bookingId],
    );
    return true;
  }
}
