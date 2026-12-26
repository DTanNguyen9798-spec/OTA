import {
  fail,
  isoDate,
  parseVnd,
  parseWith,
  splitEmail,
} from './email-text.js';
import type {
  EzcloudAmounts,
  EzcloudBooking,
  EzcloudRoom,
  ParseResult,
} from './parsed-booking.js';

const SUBJECT = /^New Booking - (.+?) cho (?:(.+) )?([A-Za-z0-9_-]{4,50})$/;
const CODE = /^Mã đặt phòng: (\S+)$/;
const DATE = String.raw`(\d{1,2}) tháng (\d{1,2}), (\d{4})`;
const WEEKDAY = String.raw`(?:Thứ [^\s,]+|Chủ [^\s,]+), `;
const PERIOD = new RegExp(`^${WEEKDAY}${DATE} - ${WEEKDAY}${DATE}$`);
const COUNTS = /^\d+ khách \. (\d{1,3}) phòng \. (\d{1,3}) đêm$/;
const GUESTS = /^Người lớn \d+ Trẻ em \d+ Em bé \d+$/;
// Bản HTML ghép hai ô bằng tab, bản chữ thuần bằng dấu cách.
const NIGHT = new RegExp(`^${DATE}[\\t ](.+)$`);
const ROOMS_START = 'Chi tiết';
const ROOMS_END = 'Tổng tạm tính:';

interface Room extends EzcloudRoom {
  dates: string[];
  prices: (number | null)[];
}

/**
 * Tách thư đơn mới của ezCloud (Agoda, cTrip) từ chữ của `readableEmail`.
 * Không kiểm thư thật hay giả: việc đó phải làm trước khi dùng kết quả.
 */
export function parseEzcloudEmail(text: string): ParseResult<EzcloudBooking> {
  return parseWith(() => {
    const { subject, lines } = splitEmail(text);
    const [, sourceName, guestName, code] =
      SUBJECT.exec(subject) ?? fail('not_new_booking');

    const codeAt = only(lines, (line) => CODE.test(line));
    const period = PERIOD.exec(lines[only(lines, (line) => PERIOD.test(line))]);
    const counts = COUNTS.exec(lines[only(lines, (line) => COUNTS.test(line))]);
    const start = only(lines, (line) => line === ROOMS_START);
    const end = only(lines, (line) => line === ROOMS_END);
    if (!period || !counts || end < start) fail('unexpected_format');
    const [, d1, m1, y1, d2, m2, y2] = period;
    const checkInDate = isoDate(y1, m1, d1) ?? fail('unexpected_format');
    const checkOutDate = isoDate(y2, m2, d2) ?? fail('unexpected_format');
    const rooms = readRooms(lines.slice(start + 1, end));

    const nights = Number(counts[2]);
    const expected = Array.from({ length: nights }, (_, i) =>
      addDays(checkInDate, i),
    ).join();
    if (
      CODE.exec(lines[codeAt])?.[1] !== code ||
      nights < 1 ||
      addDays(checkInDate, nights) !== checkOutDate ||
      rooms.length !== Number(counts[1]) ||
      rooms.some((room) => room.dates.join() !== expected)
    ) {
      fail('inconsistent');
    }
    return {
      externalCode: code,
      guestName: guestName ?? null,
      // Ô trạng thái đứng ngay sau mã đơn; thiếu ô này thì dòng kế là ngày ở.
      paymentStatus: PERIOD.test(lines[codeAt + 1]) ? null : lines[codeAt + 1],
      sourceName,
      checkInDate,
      checkOutDate,
      rooms: rooms.map(({ roomTypeName, ratePlanName }) => ({
        roomTypeName,
        ratePlanName,
      })),
      amounts: readAmounts(lines.slice(end), rooms),
    };
  });
}

/** Vị trí dòng duy nhất khớp. Lặp lại là có chữ lạ (vd. ghi chú của khách) giả nhãn: không đoán. */
function only(lines: string[], matches: (line: string) => boolean): number {
  const at = lines.findIndex(matches);
  if (at < 0 || lines.findLastIndex(matches) !== at) fail('unexpected_format');
  return at;
}

/**
 * Mỗi phòng: hạng, `HẠNG + gói giá`, tên người ở (có thể thiếu), số người, từng đêm kèm giá,
 * ghi chú.
 */
function readRooms(lines: string[]): Room[] {
  const rooms: Room[] = [];
  let at = 0;
  while (at < lines.length) {
    const guests = lines.findIndex((line, i) => i >= at && GUESTS.test(line));
    const head = lines.slice(at, guests < 0 ? at : guests);
    if (head.length < 2 || head.length > 3) fail('unexpected_format');
    const [roomTypeName, roomAndPlan] = head;
    const dates: string[] = [];
    const prices: (number | null)[] = [];
    let ratePlanName = '';
    at = guests + 1;
    for (;;) {
      const night = NIGHT.exec(lines[at] ?? '');
      if (!night) break;
      const [, day, month, year, plan] = night;
      dates.push(isoDate(year, month, day) ?? fail('unexpected_format'));
      prices.push(parseVnd(lines[at + 1]));
      // Mỗi đêm một gói giá: chưa có mẫu, để xem tay.
      if (ratePlanName && plan !== ratePlanName) fail('unexpected_format');
      ratePlanName = plan;
      at += 2;
    }
    // Khớp gói giá thì chắc `head` là tên hạng, không phải ghi chú nhiều dòng của phòng trước.
    if (
      !ratePlanName ||
      !roomAndPlan.endsWith(` + ${ratePlanName}`) ||
      !lines[at]?.startsWith('Ghi chú:')
    ) {
      fail('unexpected_format');
    }
    at += 1;
    rooms.push({ roomTypeName, ratePlanName, dates, prices });
  }
  return rooms;
}

function readAmounts(lines: string[], rooms: Room[]): EzcloudAmounts | null {
  const vnd = (label: string) => {
    const at = lines.indexOf(label);
    return at < 0 || lines.lastIndexOf(label) !== at
      ? null
      : parseVnd(lines[at + 1]);
  };
  const subtotalVnd = vnd(ROOMS_END);
  const taxVnd = vnd('Thuế phí áp dụng:');
  const discount = vnd('Khuyến mại:');
  const totalVnd = vnd('Tổng tiền:');
  const commissionVnd = vnd('Hoa hồng:');
  const nightlyVnd = rooms.map((room) =>
    room.prices.filter((price) => price !== null),
  );
  if (
    subtotalVnd === null ||
    taxVnd === null ||
    discount === null ||
    totalVnd === null ||
    commissionVnd === null ||
    rooms.some((room) => room.prices.includes(null))
  ) {
    return null;
  }
  const discountVnd = Math.abs(discount);
  const nightly = nightlyVnd.flat();
  const parts = [...nightly, subtotalVnd, taxVnd, totalVnd, commissionVnd];
  if (
    parts.some((part) => part < 0) ||
    nightly.reduce((sum, price) => sum + price, 0) !== subtotalVnd ||
    subtotalVnd + taxVnd - discountVnd !== totalVnd
  ) {
    return null;
  }
  return {
    nightlyVnd,
    subtotalVnd,
    taxVnd,
    discountVnd,
    totalVnd,
    commissionVnd,
  };
}

function addDays(date: string, days: number): string {
  const at = new Date(`${date}T00:00:00Z`);
  at.setUTCDate(at.getUTCDate() + days);
  return at.toISOString().slice(0, 10);
}
