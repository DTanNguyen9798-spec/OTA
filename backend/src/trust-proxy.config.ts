import { isIP } from 'node:net';
import type { NestExpressApplication } from '@nestjs/platform-express';

/**
 * Biến môi trường bật "trust proxy" của Express. Giới hạn tần suất (ThrottlerGuard) đếm theo
 * `req.ip`; sau reverse proxy mà không bật thì mọi khách chung IP của proxy, chung hạn mức.
 */
export const TRUST_PROXY_ENV = 'TRUST_PROXY';

/** Số proxy tối đa cho dạng đếm bước. Chuỗi proxy thật hiếm khi dài hơn. */
export const TRUST_PROXY_MAX_HOPS = 5;

const NAMED_RANGES = new Set(['loopback', 'linklocal', 'uniquelocal']);

/** Giá trị coi như tắt. Bỏ trống cũng là tắt (mặc định). */
const OFF_VALUES = new Set(['', 'off', 'false', '0']);

export type TrustProxySetting = number | string[];

function isValidAddressOrSubnet(item: string): boolean {
  if (NAMED_RANGES.has(item)) return true;
  const slash = item.indexOf('/');
  const address = slash === -1 ? item : item.slice(0, slash);
  const version = isIP(address);
  if (version === 0) return false;
  if (slash === -1) return true;
  const prefixText = item.slice(slash + 1);
  if (!/^\d{1,3}$/.test(prefixText)) return false;
  const prefix = Number(prefixText);
  // Prefix 0 (vd. 0.0.0.0/0, ::/0) là tin mọi địa chỉ: không cho.
  return prefix >= 1 && prefix <= (version === 4 ? 32 : 128);
}

/**
 * Đọc `TRUST_PROXY`. Trả `undefined` khi tắt (mặc định). Giá trị hợp lệ:
 * - số nguyên 1..TRUST_PROXY_MAX_HOPS: số proxy đứng trước máy chủ;
 * - danh sách IP/subnet (CIDR) hoặc `loopback`, `linklocal`, `uniquelocal`, ngăn bằng dấu phẩy.
 * Không nhận `true` hay subnet /0 (tin mọi X-Forwarded-For). Giá trị sai thì ném lỗi để máy chủ
 * không khởi động với cấu hình mơ hồ.
 */
export function readTrustProxy(
  env: NodeJS.ProcessEnv = process.env,
): TrustProxySetting | undefined {
  const raw = (env[TRUST_PROXY_ENV] ?? '').trim();
  if (OFF_VALUES.has(raw.toLowerCase())) return undefined;

  if (/^\d+$/.test(raw)) {
    const hops = Number(raw);
    if (hops >= 1 && hops <= TRUST_PROXY_MAX_HOPS) return hops;
    throw new Error(
      `${TRUST_PROXY_ENV}: so proxy phai tu 1 den ${TRUST_PROXY_MAX_HOPS}`,
    );
  }

  const items = raw.split(',').map((item) => item.trim());
  const bad = items.filter((item) => !isValidAddressOrSubnet(item));
  if (bad.length > 0) {
    // Không in giá trị nhận được: có thể là thứ khác dán nhầm vào biến.
    throw new Error(
      `${TRUST_PROXY_ENV}: khong hop le. Dung so proxy (1-${TRUST_PROXY_MAX_HOPS}) hoac danh sach IP/CIDR, loopback, linklocal, uniquelocal. Khong nhan true hay /0`,
    );
  }
  return items;
}

/** Bật "trust proxy" theo `TRUST_PROXY`; tắt thì không đụng gì (Express mặc định không tin). */
export function applyTrustProxy(
  app: NestExpressApplication,
  env: NodeJS.ProcessEnv = process.env,
): TrustProxySetting | undefined {
  const setting = readTrustProxy(env);
  if (setting !== undefined) app.set('trust proxy', setting);
  return setting;
}
