import {
  createCipheriv,
  createDecipheriv,
  randomBytes,
  timingSafeEqual,
} from 'node:crypto';

/**
 * Mã hoá cấp trường: AES-256-GCM (AEAD), mỗi lần mã hoá một IV ngẫu nhiên 12 byte.
 *
 * Khoá lấy từ `FIELD_ENCRYPTION_KEYS`: `<phiên bản>:<base64 của đúng 32 byte>`, nhiều khoá
 * ngăn bằng dấu phẩy, ví dụ `1:...,2:...`. Khoá có số phiên bản lớn nhất dùng để mã hoá;
 * mọi khoá trong danh sách đều giải mã được. Đổi khoá: thêm khoá mới với số lớn hơn, giữ khoá
 * cũ tới khi mọi dòng đã mã hoá lại.
 *
 * Bản mã: `v<phiên bản>.<base64url(iv | bản mã | tag)>`. Bản mã gắn với `context` (AAD):
 * chép bản mã sang dòng khác hay cột khác thì giải mã thất bại.
 */
export const FIELD_KEYS_ENV = 'FIELD_ENCRYPTION_KEYS';

const ALGORITHM = 'aes-256-gcm';
const KEY_BYTES = 32;
const IV_BYTES = 12;
const TAG_BYTES = 16;
const MAX_VERSION = 65_535;
const CIPHERTEXT = /^v([0-9]{1,5})\.([A-Za-z0-9_-]+)$/;

/** Thiếu khoá hoặc khoá sai định dạng: tính năng cần mã hoá tắt, máy chủ vẫn chạy. */
export class FieldCryptoUnavailableError extends Error {
  constructor() {
    super('Chua cau hinh khoa ma hoa cap truong');
  }
}

/** Không nói rõ vì sao (khoá sai, bản mã bị sửa, sai ngữ cảnh), cũng không kèm dữ liệu. */
export class FieldDecryptError extends Error {
  constructor() {
    super('Khong giai ma duoc truong da ma hoa');
  }
}

export class FieldCrypto {
  private readonly keys: ReadonlyMap<number, Buffer>;
  private readonly activeVersion: number | null;

  /** Không ném lỗi: cấu hình sai thì `available = false` và `problem` nói lý do (không chứa khoá). */
  readonly problem: string | null;

  constructor(config: string | undefined) {
    const parsed = parseKeys(config);
    if (typeof parsed === 'string') {
      this.keys = new Map();
      this.activeVersion = null;
      this.problem = parsed;
      return;
    }
    this.keys = parsed;
    this.activeVersion = Math.max(...parsed.keys());
    this.problem = null;
  }

  static fromEnv(env: NodeJS.ProcessEnv = process.env): FieldCrypto {
    return new FieldCrypto(env[FIELD_KEYS_ENV]);
  }

  get available(): boolean {
    return this.activeVersion !== null;
  }

  encrypt(plaintext: string, context: string): string {
    if (this.activeVersion === null) throw new FieldCryptoUnavailableError();
    const key = this.keys.get(this.activeVersion)!;
    const iv = randomBytes(IV_BYTES);
    const cipher = createCipheriv(ALGORITHM, key, iv, {
      authTagLength: TAG_BYTES,
    });
    cipher.setAAD(Buffer.from(context, 'utf8'));
    const body = Buffer.concat([
      cipher.update(plaintext, 'utf8'),
      cipher.final(),
    ]);
    const packed = Buffer.concat([iv, body, cipher.getAuthTag()]);
    return `v${this.activeVersion}.${packed.toString('base64url')}`;
  }

  decrypt(ciphertext: string, context: string): string {
    if (this.activeVersion === null) throw new FieldCryptoUnavailableError();
    const match = CIPHERTEXT.exec(ciphertext);
    const key = match && this.keys.get(Number(match[1]));
    if (!match || !key) throw new FieldDecryptError();
    const packed = Buffer.from(match[2], 'base64url');
    if (packed.length < IV_BYTES + TAG_BYTES) throw new FieldDecryptError();
    try {
      const decipher = createDecipheriv(
        ALGORITHM,
        key,
        packed.subarray(0, IV_BYTES),
        { authTagLength: TAG_BYTES },
      );
      decipher.setAAD(Buffer.from(context, 'utf8'));
      decipher.setAuthTag(packed.subarray(packed.length - TAG_BYTES));
      return Buffer.concat([
        decipher.update(packed.subarray(IV_BYTES, packed.length - TAG_BYTES)),
        decipher.final(),
      ]).toString('utf8');
    } catch {
      throw new FieldDecryptError();
    }
  }

  /** Phiên bản khoá đang dùng để mã hoá; null khi chưa có khoá. */
  get activeKeyVersion(): number | null {
    return this.activeVersion;
  }

  /** Bản mã này có cần mã hoá lại bằng khoá mới nhất không. */
  needsReencrypt(ciphertext: string): boolean {
    return (keyVersionOf(ciphertext) ?? Number.NaN) !== this.activeVersion;
  }
}

/** Phiên bản khoá ghi trong bản mã; null khi bản mã sai định dạng. */
export function keyVersionOf(ciphertext: string): number | null {
  const match = CIPHERTEXT.exec(ciphertext);
  return match ? Number(match[1]) : null;
}

/** Trả chuỗi mô tả lỗi (không chứa khoá) hoặc bảng khoá theo phiên bản. */
function parseKeys(config: string | undefined): Map<number, Buffer> | string {
  if (!config?.trim()) return `thieu ${FIELD_KEYS_ENV}`;
  const keys = new Map<number, Buffer>();
  for (const [index, entry] of config.split(',').entries()) {
    const match = /^\s*([0-9]{1,5}):([A-Za-z0-9+/_-]+={0,2})\s*$/.exec(entry);
    const where = `${FIELD_KEYS_ENV}, muc thu ${index + 1}`;
    if (!match) return `${where}: can dang <phien ban>:<base64>`;
    const version = Number(match[1]);
    if (version < 1 || version > MAX_VERSION) {
      return `${where}: phien ban phai tu 1 den ${MAX_VERSION}`;
    }
    if (keys.has(version)) return `${where}: trung phien ban ${version}`;
    const key = Buffer.from(match[2], 'base64');
    if (key.length !== KEY_BYTES) {
      return `${where}: khoa phai dung ${KEY_BYTES} byte`;
    }
    // Khoá toàn số 0 thường là giá trị mẫu chép nhầm.
    if (timingSafeEqual(key, Buffer.alloc(KEY_BYTES))) {
      return `${where}: khoa toan so 0`;
    }
    for (const [other, existing] of keys) {
      if (timingSafeEqual(existing, key)) {
        return `${where}: trung khoa voi phien ban ${other}`;
      }
    }
    keys.set(version, key);
  }
  return keys;
}
