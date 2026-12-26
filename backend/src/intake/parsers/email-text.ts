import type { ParseFailure, ParseResult } from './parsed-booking.js';

// `readableEmail` cắt header ở 2000 ký tự, trừ khi nó trả nguyên thư gốc. Dài hơn thì coi như
// không có tiêu đề: biểu thức tìm tiêu đề chạy rất lâu trên dòng dài.
const SUBJECT_MAX = 2100;

/** Dừng tách thư. Chỉ mang mã lý do, không mang nội dung thư. */
class ParseError extends Error {
  constructor(readonly reason: ParseFailure) {
    super(reason);
  }
}

export function fail(reason: ParseFailure): never {
  throw new ParseError(reason);
}

export function parseWith<T>(parse: () => T): ParseResult<T> {
  try {
    return { ok: true, booking: parse() };
  } catch (error) {
    if (error instanceof ParseError) return { ok: false, reason: error.reason };
    throw error;
  }
}

/** Tách đầu ra của `readableEmail`: header đứng trước dòng trống đầu tiên. */
export function splitEmail(text: string): { subject: string; lines: string[] } {
  const gap = text.indexOf('\n\n');
  const head = gap < 0 ? text : text.slice(0, gap);
  const subject = /^Subject: (.*)$/m.exec(head)?.[1] ?? '';
  if (subject.length > SUBJECT_MAX) return { subject: '', lines: [] };
  return {
    // Chuyển tiếp tay thì Gmail, Outlook thêm `Fwd:`, `Fw:`.
    subject: subject.replace(/^(?:fwd?:\s*)+/i, '').trim(),
    lines: (gap < 0 ? '' : text.slice(gap))
      .split('\n')
      .map((line) => line.trim())
      .filter(Boolean),
  };
}

/** `440.000 VND`, `440,000 VND`, `-222.000 VND`. Có phần lẻ hay dạng khác thì null. */
export function parseVnd(text: string | undefined): number | null {
  const match = /^(-?)(\d{1,3}(?:[.,]\d{3}){0,3}) VND$/.exec(text ?? '');
  if (!match) return null;
  const value = Number(match[2].replace(/[.,]/g, ''));
  return match[1] && value ? -value : value;
}

/** `YYYY-MM-DD`, hoặc undefined khi ngày không có thật (31/2). */
export function isoDate(
  year: string,
  month: string,
  day: string,
): string | undefined {
  const iso = `${year}-${month.padStart(2, '0')}-${day.padStart(2, '0')}`;
  const date = new Date(`${iso}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(iso)
    ? iso
    : undefined;
}
