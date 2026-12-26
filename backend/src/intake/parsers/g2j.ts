import {
  fail,
  isoDate,
  parseVnd,
  parseWith,
  splitEmail,
} from './email-text.js';
import type { G2jAmounts, G2jBooking, ParseResult } from './parsed-booking.js';

const SUBJECT = /^Go2Joy - Thông báo có đặt phòng mới - (\d{4,20})$/;
const SECTION_START = 'Chi tiết đặt phòng';
const LAST_LABEL = 'Tình trạng thanh toán';
const LABELS = new Set([
  'Tên khách',
  'Mã đặt phòng',
  'Loại phòng',
  'Loại đặt phòng',
  'Thời gian nhận phòng ~ trả phòng',
  'Tiền phòng',
  'Phụ thu',
  'Tiền sản phẩm',
  'Phí dịch vụ',
  'Giảm giá/Khuyến mãi',
  'Số tiền thanh toán',
  LAST_LABEL,
]);

/**
 * Tách thư đơn mới của G2J từ chữ của `readableEmail`. Thư song ngữ, chỉ đọc phần tiếng Việt.
 * Không kiểm thư thật hay giả: việc đó phải làm trước khi dùng kết quả.
 */
export function parseG2jEmail(text: string): ParseResult<G2jBooking> {
  return parseWith(() => {
    const { subject, lines } = splitEmail(text);
    const code = SUBJECT.exec(subject)?.[1] ?? fail('not_new_booking');
    const fields = readFields(lines);
    const required = (label: string) =>
      fields.get(label) ?? fail('unexpected_format');

    const roomTypeName = required('Loại phòng');
    // Mới có mẫu đơn giờ. Đơn qua đêm, theo ngày chưa biết thư ghi chữ gì: để xem tay.
    if (required('Loại đặt phòng') !== 'Giờ') fail('unexpected_format');
    const [startsAt, endsAt] = readPeriod(
      required('Thời gian nhận phòng ~ trả phòng'),
    );
    if (required('Mã đặt phòng') !== code || endsAt <= startsAt) {
      fail('inconsistent');
    }
    return {
      externalCode: code,
      // Phần chữ thuần bọc chữ in đậm bằng dấu sao.
      guestName: fields.get('Tên khách')?.replace(/^\*(.+)\*$/, '$1') ?? null,
      paymentStatus: readPaymentStatus(fields.get(LAST_LABEL)),
      roomTypeName,
      stayType: 'hour',
      startsAt,
      endsAt,
      amounts: readAmounts(fields),
    };
  });
}

/**
 * Thư xếp nhãn theo cột: `Mã đặt phòng`, `Loại phòng` rồi mới tới hai giá trị. Mỗi giá trị thuộc
 * nhãn chờ lâu nhất. Ô trống làm các giá trị sau lệch nhãn, bước kiểm dạng sẽ loại.
 */
function readFields(lines: string[]): Map<string, string> {
  // Xét cả thư: tên khách nhiều dòng có thể chứa nguyên một khối nhãn giả đứng trước khối thật.
  const labels = lines.filter(
    (line) => line === SECTION_START || LABELS.has(line),
  );
  const start = lines.indexOf(SECTION_START);
  if (start < 0 || new Set(labels).size !== labels.length) {
    fail('unexpected_format');
  }
  const fields = new Map<string, string>();
  const waiting: string[] = [];
  for (const line of lines.slice(start + 1)) {
    // Phần chữ thuần ngăn các khối bằng một dòng toàn gạch ngang.
    if (/^-{5,}$/.test(line)) continue;
    if (LABELS.has(line)) {
      waiting.push(line);
      continue;
    }
    // Dòng thừa: giá trị bị ngắt làm hai dòng, đọc tiếp thì cụt tên hạng phòng.
    const label = waiting.shift() ?? fail('unexpected_format');
    fields.set(label, line);
    if (label === LAST_LABEL) return fields;
  }
  return fail('unexpected_format');
}

/** Ô trống thì dòng đọc được là câu khác của thư: bỏ. */
function readPaymentStatus(text: string | undefined): string | null {
  return text && /^(?:Đã|Chưa) thanh toán/.test(text) ? text : null;
}

function readPeriod(text: string): [Date, Date] {
  const [from, to, ...rest] = text.split('~').map((part) => part.trim());
  if (!to || rest.length > 0) fail('unexpected_format');
  return [readTime(from), readTime(to)];
}

/** `16:30, 14/12/2026`, giờ Việt Nam. */
function readTime(text: string): Date {
  const match =
    /^([01]\d|2[0-3]):([0-5]\d), (\d{2})\/(\d{2})\/(\d{4})$/.exec(text) ??
    fail('unexpected_format');
  const [, hour, minute, day, month, year] = match;
  const date = isoDate(year, month, day) ?? fail('unexpected_format');
  return new Date(`${date}T${hour}:${minute}:00+07:00`);
}

function readAmounts(fields: Map<string, string>): G2jAmounts | null {
  const vnd = (label: string) => parseVnd(fields.get(label));
  const roomVnd = vnd('Tiền phòng');
  const extraFeeVnd = vnd('Phụ thu');
  const productVnd = vnd('Tiền sản phẩm');
  const serviceFeeVnd = vnd('Phí dịch vụ');
  const discount = vnd('Giảm giá/Khuyến mãi');
  const paidVnd = vnd('Số tiền thanh toán');
  if (
    roomVnd === null ||
    extraFeeVnd === null ||
    productVnd === null ||
    serviceFeeVnd === null ||
    discount === null ||
    paidVnd === null
  ) {
    return null;
  }
  const discountVnd = Math.abs(discount);
  const parts = [roomVnd, extraFeeVnd, productVnd, serviceFeeVnd, paidVnd];
  const sum = roomVnd + extraFeeVnd + productVnd + serviceFeeVnd - discountVnd;
  if (parts.some((part) => part < 0) || sum !== paidVnd) return null;
  return {
    roomVnd,
    extraFeeVnd,
    productVnd,
    serviceFeeVnd,
    discountVnd,
    paidVnd,
  };
}
