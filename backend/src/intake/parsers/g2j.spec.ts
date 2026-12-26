import { readFileSync } from 'node:fs';
import { readableEmail } from '../readable-email.js';
import { parseG2jEmail } from './g2j.js';

const EMAIL = readableEmail(
  readFileSync(
    new URL(
      '../../../test/fixtures/email/g2j-moi-theo-gio.eml',
      import.meta.url,
    ),
  ),
);
/** Thay lần gặp đầu trong phần tiếng Việt (đứng trước phần tiếng Anh). */
const edited = (from: string, to: string) => {
  const at = EMAIL.indexOf(from, EMAIL.indexOf('Chi tiết đặt phòng'));
  expect(at).toBeGreaterThan(0);
  return EMAIL.slice(0, at) + to + EMAIL.slice(at + from.length);
};
const failure = (text: string) => {
  const result = parseG2jEmail(text);
  return result.ok ? 'ok' : result.reason;
};
const booking = (text: string) => {
  const result = parseG2jEmail(text);
  if (!result.ok) throw new Error(result.reason);
  return result.booking;
};

describe('parseG2jEmail', () => {
  it('đọc đủ đơn giờ, giờ theo giờ Việt Nam', () => {
    expect(booking(EMAIL)).toEqual({
      externalCode: '5000001',
      guestName: 'Khách Mẫu',
      paymentStatus: 'Đã thanh toán (Credit Card)',
      roomTypeName: 'FS Theo giờ - DELUXE HOTEL',
      stayType: 'hour',
      startsAt: new Date('2026-12-14T09:30:00Z'),
      endsAt: new Date('2026-12-14T11:30:00Z'),
      amounts: {
        roomVnd: 440_000,
        extraFeeVnd: 0,
        productVnd: 0,
        serviceFeeVnd: 3_000,
        discountVnd: 222_000,
        paidVnd: 221_000,
      },
    });
  });

  it('thư không qua chuyển tiếp tay (tiêu đề không có Fwd) vẫn đọc được', () => {
    expect(failure(EMAIL.replace('Subject: Fwd: ', 'Subject: '))).toBe('ok');
  });

  it.each([
    'Go2Joy - Thông báo huỷ đặt phòng - 5000001',
    'Re: Go2Joy - Thông báo có đặt phòng mới - 5000001',
    '',
  ])('tiêu đề "%s" không phải đơn mới', (subject) => {
    expect(
      failure(EMAIL.replace(/^Subject: .*$/m, `Subject: ${subject}`)),
    ).toBe('not_new_booking');
  });

  it.each([
    ['thiếu mã đơn', 'Mã đặt phòng\n', ''],
    ['ô hạng phòng trống', 'FS Theo giờ - DELUXE HOTEL\n', ''],
    ['ô tên khách trống', 'Khách Mẫu\n', ''],
    ['loại đặt chưa có mẫu', '\nGiờ\n', '\nQua đêm\n'],
    ['ngày không có thật', '18:30, 14/12/2026', '18:30, 31/02/2027'],
    ['giờ không có thật', '16:30, 14/12/2026', '24:30, 14/12/2026'],
    ['nhãn lặp', 'Phụ thu\n', 'Tiền phòng\n'],
    ['hạng phòng bị ngắt dòng', 'DELUXE HOTEL', 'DELUXE\nHOTEL'],
    ['tên khách hai dòng', 'Khách Mẫu', 'Khách\nMẫu'],
    ['mất phần chi tiết', 'Chi tiết đặt phòng\n', ''],
  ])('%s: xem tay', (_, from, to) => {
    expect(failure(edited(from, to))).toBe('unexpected_format');
  });

  it('tên khách chứa nguyên khối nhãn giả: xem tay', () => {
    const from = EMAIL.indexOf('Mã đặt phòng\n');
    const block = EMAIL.slice(from, EMAIL.indexOf('Cảm ơn sự hợp tác'));
    const fake = block.replace('DELUXE HOTEL', 'VIP');
    expect(failure(edited('Khách Mẫu\n', `Khách Mẫu\n${fake}`))).toBe(
      'unexpected_format',
    );
    // Cả khối "Chi tiết đặt phòng" lặp lại sau khối thật cũng vậy.
    expect(failure(`${EMAIL}\nChi tiết đặt phòng\n${fake}`)).toBe(
      'unexpected_format',
    );
  });

  it('ô trạng thái thanh toán trống: không lấy câu khác của thư', () => {
    const text = edited('Đã thanh toán (Credit Card)\n', '');
    expect(booking(text).paymentStatus).toBeNull();
  });

  it.each([
    ['mã khác tiêu đề', '5000001', '5000002'],
    ['giờ ra trước giờ vào', '18:30, 14/12/2026', '15:30, 14/12/2026'],
  ])('%s: xem tay', (_, from, to) => {
    expect(failure(edited(from, to))).toBe('inconsistent');
  });

  it.each([
    ['cộng không khớp', '221.000 VND', '220.000 VND'],
    ['số tiền có phần lẻ', '440.000 VND', '440.000,50 VND'],
    ['thiếu dòng tiền', 'Phụ thu\n0 VND\n', ''],
  ])('%s: vẫn ra đơn, không đoán tiền', (_, from, to) => {
    const parsed = booking(edited(from, to));
    expect(parsed.externalCode).toBe('5000001');
    expect(parsed.amounts).toBeNull();
  });
});
