import { createHash } from 'node:crypto';

const MESSAGE_ID_MAX = 500;
const ADDRESS_MAX = 254;
// Khớp CHECK `hotels_code_format`.
const HOTEL_CODE = /^[A-Z][A-Z0-9]{1,15}$/;
// Giới hạn độ dài và bắt đầu ở ranh giới: header dài cố ý không làm regex chạy bình phương.
const ADDRESS =
  /(?<![^\s<>"(),:;@[\]\\])[^\s<>"(),:;@[\]\\]{1,128}@[^\s<>"(),:;@[\]\\]{1,255}/g;

export interface EmailHeader {
  name: string;
  value: string;
}

/** Tách khối header thô, nối dòng gấp. Giữ thứ tự: máy chủ nhận sau cùng ghi ở trên cùng. */
export function parseHeaders(raw: Buffer): EmailHeader[] {
  return raw
    .toString('latin1')
    .replace(/\r?\n[ \t]+/g, ' ')
    .split(/\r?\n/)
    .flatMap((line) => {
      const colon = line.indexOf(':');
      if (colon <= 0) return [];
      return [
        {
          name: line.slice(0, colon).trim().toLowerCase(),
          value: line.slice(colon + 1).trim(),
        },
      ];
    });
}

const values = (headers: EmailHeader[], name: string) =>
  headers.filter((h) => h.name === name).map((h) => h.value);

/**
 * Mã thư để chống trùng. Thư thiếu mã, hoặc mã dài hay có ký tự lạ, thì lấy băm của
 * `fallback` (hộp thư + UID) hoặc của chính mã đó: vẫn nhận thư, không bỏ.
 */
export function messageKey(headers: EmailHeader[], fallback: string): string {
  const id = values(headers, 'message-id')[0] ?? '';
  if (id.length <= MESSAGE_ID_MAX && /^[!-~]+$/.test(id)) return id;
  const source = id ? `message-id:${id}` : `uid:${fallback}`;
  return `sha256:${createHash('sha256').update(source).digest('hex')}`;
}

/** Chỉ lấy địa chỉ, bỏ tên hiển thị. Không đọc được thì null. */
export function senderAddress(headers: EmailHeader[]): string | null {
  const from = values(headers, 'from')[0] ?? '';
  // Địa chỉ thật nằm trong <...>; tên hiển thị có thể chứa một địa chỉ khác.
  const bracketed = /<([^<>]*)>\s*$/.exec(from)?.[1];
  const address = (bracketed ?? from).match(ADDRESS)?.[0].toLowerCase();
  return address && address.length <= ADDRESS_MAX && /^[!-~]{3,}$/.test(address)
    ? address
    : null;
}

export type HotelCodeResult =
  { kind: 'code'; code: string } | { kind: 'none' } | { kind: 'ambiguous' };

/**
 * Mã khách sạn trong địa chỉ `<hộp thư>+MÃ@...`. `Delivered-To` trên cùng do Gmail ghi nên
 * được tin trước; không có mã ở đó mới xem `To`, và chỉ nhận khi ra đúng một mã.
 */
export function hotelCode(
  headers: EmailHeader[],
  mailbox: string,
): HotelCodeResult {
  const delivered = codesIn(
    values(headers, 'delivered-to').slice(0, 1),
    mailbox,
  );
  const codes =
    delivered.size > 0 ? delivered : codesIn(values(headers, 'to'), mailbox);
  if (codes.size === 0) return { kind: 'none' };
  if (codes.size > 1) return { kind: 'ambiguous' };
  return { kind: 'code', code: [...codes][0] };
}

function codesIn(lines: string[], mailbox: string): Set<string> {
  const own = splitAddress(mailbox);
  const codes = new Set<string>();
  for (const address of lines.flatMap((line) => line.match(ADDRESS) ?? [])) {
    const { local, tag, domain } = splitAddress(address);
    const code = tag.toUpperCase();
    if (local === own.local && domain === own.domain && HOTEL_CODE.test(code)) {
      codes.add(code);
    }
  }
  return codes;
}

function splitAddress(address: string) {
  const [name, host] = address.toLowerCase().split('@');
  const domain = host === 'googlemail.com' ? 'gmail.com' : host;
  const plus = name.indexOf('+');
  const base = plus < 0 ? name : name.slice(0, plus);
  return {
    // Gmail bỏ qua dấu chấm trong tên hộp thư.
    local: domain === 'gmail.com' ? base.replaceAll('.', '') : base,
    tag: plus < 0 ? '' : name.slice(plus + 1),
    domain,
  };
}
