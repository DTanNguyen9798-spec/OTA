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

/**
 * Prefix nhỏ nhất được nhận. Subnet rộng hơn (vd. 0.0.0.0/1, ::/1) gần như tin mọi địa chỉ.
 * Dải IPv6 nằm trong ::/80 (gồm ::ffff:0:0/96 ánh xạ IPv4) tính như IPv4: prefix - 96 >= 8.
 */
export const TRUST_PROXY_MIN_PREFIX_V4 = 8;
export const TRUST_PROXY_MIN_PREFIX_V6 = 32;

/** Đổi IPv6 (đã qua isIP) ra 16 byte. */
export function ipv6Bytes(address: string): number[] {
  let text = address.toLowerCase();
  const tail: number[] = [];
  const lastColon = text.lastIndexOf(':');
  const last = text.slice(lastColon + 1);
  if (last.includes('.')) {
    tail.push(...last.split('.').map(Number));
    text = text.slice(0, lastColon + 1) + '0:0';
  }
  const [head, rest] = text.includes('::')
    ? text.split('::')
    : [text, undefined];
  const toWords = (part: string) =>
    part === '' ? [] : part.split(':').map((word) => parseInt(word, 16));
  const headWords = toWords(head);
  const restWords = rest === undefined ? [] : toWords(rest);
  const words = [
    ...headWords,
    ...Array.from({ length: 8 - headWords.length - restWords.length }, () => 0),
    ...restWords,
  ];
  const bytes = words.flatMap((word) => [word >> 8, word & 0xff]);
  if (tail.length === 4) bytes.splice(12, 4, ...tail);
  return bytes;
}

function isAllowedIpv6Subnet(address: string, prefix: number): boolean {
  if (prefix < TRUST_PROXY_MIN_PREFIX_V6) return false;
  // Phần mạng (sau khi cắt theo prefix) nằm trong ::/80 thì có thể chứa dải ánh xạ IPv4
  // (::ffff:0:0/96) hoặc IPv4-compatible (::/96): bắt theo luật IPv4.
  const bytes = ipv6Bytes(address);
  const networkInLow80 = bytes.slice(0, 10).every((byte, index) => {
    const bitsInByte = Math.min(8, Math.max(0, prefix - index * 8));
    const mask = bitsInByte === 0 ? 0 : (0xff << (8 - bitsInByte)) & 0xff;
    return (byte & mask) === 0;
  });
  return !networkInLow80 || prefix - 96 >= TRUST_PROXY_MIN_PREFIX_V4;
}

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
  if (version === 4) {
    return prefix >= TRUST_PROXY_MIN_PREFIX_V4 && prefix <= 32;
  }
  return prefix <= 128 && isAllowedIpv6Subnet(address, prefix);
}

/**
 * Đọc `TRUST_PROXY`. Trả `undefined` khi tắt (mặc định). Giá trị hợp lệ:
 * - số nguyên 1..TRUST_PROXY_MAX_HOPS: số proxy đứng trước máy chủ;
 * - danh sách IP/subnet (CIDR) hoặc `loopback`, `linklocal`, `uniquelocal`, ngăn bằng dấu phẩy.
 * Không nhận `true` hay subnet rộng (IPv4 dưới /8, IPv6 dưới /32, dải ánh xạ IPv4 dưới /104). Giá trị sai thì ném lỗi để máy chủ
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
      `${TRUST_PROXY_ENV}: khong hop le. Dung so proxy (1-${TRUST_PROXY_MAX_HOPS}) hoac danh sach IP/CIDR, loopback, linklocal, uniquelocal. Khong nhan true hay subnet rong (IPv4 duoi /8, IPv6 duoi /32)`,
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
