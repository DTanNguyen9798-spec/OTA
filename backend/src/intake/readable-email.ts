import { parseHeaders } from './email-headers.js';
import { htmlToText } from './html-to-text.js';

const SHOWN_HEADERS = ['From', 'Reply-To', 'To', 'Cc', 'Date', 'Subject'];
const HEADER_MAX = 2000;
const HEADER_LINES_MAX = 20;
// RFC 2046 cho tối đa 70. Dài quá thì mỗi lần tìm dấu ngăn phải so rất lâu.
const BOUNDARY_MAX = 200;
const MAX_DEPTH = 10;
const MAX_PARTS = 500;
// Nhãn hay bị khai sai cho chữ UTF-8: đọc được bằng UTF-8 thì tin UTF-8.
const MAYBE_UTF8 =
  /^(?:|utf-?8|us-ascii|ascii|iso-8859-1|latin1|windows-1252)$/;

// Ký tự điều khiển chiều chữ: dùng để giả địa chỉ, số tiền.
const BIDI = /[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/g;

interface Text {
  text: string;
  /** false = có phần lấy từ HTML. */
  plain: boolean;
  /** Số phần không hiện: tệp đính kèm, ảnh, bản khác của cùng nội dung. */
  omitted: number;
}

/**
 * Thư gốc (MIME) thành chữ đọc được: vài header chính và nội dung, bỏ tệp đính kèm. Thư có thể
 * bị cắt ở `RAW_MAX_BYTES` hoặc cố ý viết sai: không bao giờ ném lỗi, không tìm được phần chữ
 * thì trả nguyên thư. Kết quả là chữ thô, không được dựng thành HTML.
 */
export function readableEmail(raw: Buffer): string {
  try {
    // latin1: mỗi byte đúng một ký tự, đổi lại thành byte không mất gì.
    const { text, omitted } = readMessage(raw.toString('latin1'), 0, {
      parts: 0,
    });
    if (text) return omitted ? `${text}\n\n[đã bỏ ${omitted} phần]` : text;
  } catch {
    // Quá nhiều tầng, quá nhiều phần, dấu ngăn quá dài. Không ghi lỗi: có thể kèm nội dung thư.
  }
  return raw.toString('utf8').replace(BIDI, '');
}

/** Rỗng khi không có header quen thuộc hoặc không có phần chữ. */
function readMessage(
  source: string,
  depth: number,
  budget: { parts: number },
): Text {
  const headers = parseHeaders(Buffer.from(split(source).head, 'latin1'));
  const shown = SHOWN_HEADERS.flatMap((name) => {
    const found = headers.filter((h) => h.name === name.toLowerCase());
    const lines = found
      .slice(0, HEADER_LINES_MAX)
      .map((h) => `${name}: ${decodeHeader(h.value)}`);
    const dropped = found.length - lines.length;
    return dropped ? [...lines, `[đã bỏ ${dropped} dòng ${name}]`] : lines;
  });
  const part = readPart(source, depth, budget);
  const text =
    shown.length > 0 && part.text ? `${shown.join('\n')}\n\n${part.text}` : '';
  return { ...part, text };
}

function readPart(
  source: string,
  depth: number,
  budget: { parts: number },
): Text {
  if (depth > MAX_DEPTH || ++budget.parts > MAX_PARTS) {
    throw new Error('Thu qua nhieu phan');
  }
  const { head, body } = split(source);
  const headers = parseHeaders(Buffer.from(head, 'latin1'));
  const header = (name: string) =>
    headers.find((h) => h.name === name)?.value.slice(0, HEADER_MAX) ?? '';
  const skipped = { text: '', plain: true, omitted: 1 };
  if (/^attachment\b/i.test(header('content-disposition'))) return skipped;

  const contentType = header('content-type');
  const type =
    /^[\w.+-]+\/[\w.+-]+/.exec(contentType)?.[0].toLowerCase() ?? 'text/plain';
  if (type.startsWith('multipart/')) {
    const found = splitParts(body, parameter(contentType, 'boundary'))
      .map((part) => readPart(part, depth + 1, budget))
      .filter((part) => part.text || part.omitted);
    const readable = found.filter((part) => part.text);
    if (type === 'multipart/alternative' && readable.length > 0) {
      const chosen = readable.find((part) => part.plain) ?? readable[0];
      return { ...chosen, omitted: chosen.omitted + found.length - 1 };
    }
    return {
      text: readable.map((part) => part.text).join('\n\n'),
      plain: readable.every((part) => part.plain),
      omitted: found.reduce((sum, part) => sum + part.omitted, 0),
    };
  }
  if (type === 'message/rfc822') {
    const inner = readMessage(body, depth + 1, budget);
    return inner.text ? inner : skipped;
  }
  if (type !== 'text/plain' && type !== 'text/html') return skipped;

  const decoded = decodeCharset(
    decodeTransfer(body, header('content-transfer-encoding').toLowerCase()),
    parameter(contentType, 'charset'),
  );
  const plain = type === 'text/plain';
  return {
    text: clean(plain ? decoded : htmlToText(decoded)),
    plain,
    omitted: 0,
  };
}

/** Header và nội dung cách nhau bằng dòng trống đầu tiên. */
function split(source: string): { head: string; body: string } {
  const first = /^\r?\n/.exec(source);
  if (first) return { head: '', body: source.slice(first[0].length) };
  const gap = /\n\r?\n/.exec(source);
  return gap
    ? {
        head: source.slice(0, gap.index),
        body: source.slice(gap.index + gap[0].length),
      }
    : { head: source, body: '' };
}

/** Thiếu dấu kết thúc (thư bị cắt) thì phần cuối kéo tới hết thư. */
function splitParts(body: string, boundary: string): string[] {
  if (!boundary) return [];
  if (boundary.length > BOUNDARY_MAX) throw new Error('Dau ngan qua dai');
  const source = `\n${body}`;
  const mark = `\n--${boundary}`;
  const parts: string[] = [];
  let start = -1;
  let at = source.indexOf(mark);
  while (at >= 0) {
    const newline = source.indexOf('\n', at + 1);
    const end = newline < 0 ? source.length : newline;
    const tail = /^(--)?[ \t]*\r?$/.exec(source.slice(at + mark.length, end));
    if (tail) {
      if (start >= 0) parts.push(source.slice(start, at));
      if (tail[1]) return parts;
      start = end + 1;
    }
    at = source.indexOf(mark, end);
  }
  if (start >= 0) parts.push(source.slice(start));
  return parts;
}

function parameter(value: string, name: string): string {
  const pairs = value.matchAll(
    /;\s*([^\s=;]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s;]*))/g,
  );
  for (const [, key, quoted, bare] of pairs) {
    if (key.toLowerCase() === name) {
      return quoted?.replace(/\\(.)/g, '$1') ?? bare;
    }
  }
  return '';
}

function decodeTransfer(body: string, encoding: string): Buffer {
  if (encoding.startsWith('base64')) {
    // `--` là dấu ngăn phần bị cắt dở, không phải base64.
    const [data] = body.split(/^--/m, 1);
    return Buffer.from(data.replace(/[^A-Za-z0-9+/=]/g, ''), 'base64');
  }
  if (encoding.startsWith('quoted-printable')) {
    return unescapeQuoted(
      body.replace(/=[ \t]*\r?\n/g, '').replace(/=[\dA-Fa-f]?$/, ''),
    );
  }
  return Buffer.from(body, 'latin1');
}

function unescapeQuoted(value: string): Buffer {
  return Buffer.from(
    value.replace(/=([\dA-Fa-f]{2})/g, (_, hex: string) =>
      String.fromCharCode(parseInt(hex, 16)),
    ),
    'latin1',
  );
}

function decodeCharset(bytes: Buffer, charset: string): string {
  const label = charset.trim().toLowerCase();
  if (MAYBE_UTF8.test(label)) {
    try {
      return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    } catch {
      // Không phải UTF-8 (hoặc bị cắt giữa một chữ): đọc theo nhãn ở dưới.
    }
  }
  let decoder: TextDecoder;
  try {
    decoder = new TextDecoder(label || 'utf-8');
  } catch {
    decoder = new TextDecoder('utf-8');
  }
  const text = decoder.decode(bytes);
  // windows-1258 để dấu thanh rời. Ghép từng chữ: `normalize` cả thư thì một chuỗi dấu dài cố
  // ý làm nó chạy bình phương.
  return decoder.encoding === 'windows-1258'
    ? text.replace(/\P{M}\p{M}{1,2}/gu, (letter) => letter.normalize('NFC'))
    : text;
}

/** Giải mã `=?UTF-8?B?...?=`, luôn ra một dòng để thư không giả được header khác. */
function decodeHeader(value: string): string {
  const source = value.slice(0, HEADER_MAX);
  const chunks: { bytes: Buffer; charset: string }[] = [];
  let end = 0;
  let encodedBefore = false;
  for (const match of source.matchAll(
    /=\?([^?\s]{1,60})\?([bq])\?([^?]*)\?=/gi,
  )) {
    const gap = source.slice(end, match.index);
    const joined = encodedBefore && gap.trim() === '';
    if (gap && !joined) {
      chunks.push({ bytes: Buffer.from(gap, 'latin1'), charset: '' });
    }
    const charset = match[1].split('*')[0].toLowerCase();
    const bytes =
      match[2].toLowerCase() === 'b'
        ? Buffer.from(match[3], 'base64')
        : unescapeQuoted(match[3].replaceAll('_', ' '));
    const last = chunks.at(-1);
    // Có nơi gửi cắt đôi một chữ có dấu sang hai cụm: nối byte trước rồi mới giải mã.
    if (joined && last?.charset === charset) {
      last.bytes = Buffer.concat([last.bytes, bytes]);
    } else {
      chunks.push({ bytes, charset });
    }
    end = match.index + match[0].length;
    encodedBefore = true;
  }
  chunks.push({ bytes: Buffer.from(source.slice(end), 'latin1'), charset: '' });
  const text = chunks
    .map((chunk) => decodeCharset(chunk.bytes, chunk.charset))
    .join('')
    .replace(BIDI, '')
    .replace(/[\p{Cc}\u2028\u2029]+/gu, ' ')
    .trim();
  return value.length > HEADER_MAX ? `${text}…` : text;
}

function clean(text: string): string {
  return text
    .replace(/\r\n?/g, '\n')
    .replace(/(?![\t\n])\p{Cc}/gu, '')
    .replace(BIDI, '')
    .trim();
}
