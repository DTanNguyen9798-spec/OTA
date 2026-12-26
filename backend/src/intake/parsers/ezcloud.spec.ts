import { readFileSync } from 'node:fs';
import { readableEmail } from '../readable-email.js';
import { parseEzcloudEmail } from './ezcloud.js';

const load = (name: string) =>
  readableEmail(
    readFileSync(
      new URL(`../../../test/fixtures/email/${name}.eml`, import.meta.url),
    ),
  );
const AGODA = load('ezcloud-moi-agoda');
const CTRIP = load('ezcloud-moi-ctrip-2-phong');

const edited = (email: string, from: string, to: string) => {
  expect(email).toContain(from);
  return email.replace(from, to);
};
const failure = (text: string) => {
  const result = parseEzcloudEmail(text);
  return result.ok ? 'ok' : result.reason;
};
const booking = (text: string) => {
  const result = parseEzcloudEmail(text);
  if (!result.ok) throw new Error(result.reason);
  return result.booking;
};

describe('parseEzcloudEmail', () => {
  it('đọc đủ đơn Agoda một phòng một đêm', () => {
    expect(booking(AGODA)).toEqual({
      externalCode: '5000001_ZZ0000',
      guestName: 'Le Binh',
      paymentStatus: 'Chờ thanh toán',
      sourceName: 'Agoda',
      checkInDate: '2026-12-10',
      checkOutDate: '2026-12-11',
      rooms: [{ roomTypeName: 'Standard', ratePlanName: 'STD - AGODA' }],
      amounts: {
        nightlyVnd: [[700_000]],
        subtotalVnd: 700_000,
        taxVnd: 0,
        discountVnd: 0,
        totalVnd: 700_000,
        commissionVnd: 175_000,
      },
    });
  });

  it('đọc đủ đơn cTrip hai phòng hai đêm, phòng sau không có tên người ở', () => {
    const room = { roomTypeName: 'Standard', ratePlanName: 'STD - CTRIP' };
    expect(booking(CTRIP)).toEqual({
      externalCode: '5000002_ZZ0000',
      guestName: 'TRAN VANA',
      paymentStatus: 'Chờ thanh toán',
      sourceName: 'cTrip',
      checkInDate: '2026-11-11',
      checkOutDate: '2026-11-13',
      rooms: [room, room],
      amounts: {
        nightlyVnd: [
          [695_974, 695_974],
          [695_974, 695_974],
        ],
        subtotalVnd: 2_783_896,
        taxVnd: 0,
        discountVnd: 0,
        totalVnd: 2_783_896,
        commissionVnd: 0,
      },
    });
  });

  it('đọc được ngày Chủ Nhật, đơn qua năm mới', () => {
    const text = AGODA.replaceAll(
      '10 tháng 12, 2026',
      '31 tháng 12, 2026',
    ).replace('Thứ Sáu, 11 tháng 12, 2026', 'Chủ Nhật, 1 tháng 1, 2027');
    expect(booking(text)).toMatchObject({
      checkInDate: '2026-12-31',
      checkOutDate: '2027-01-01',
    });
  });

  it.each([
    'Cancel Booking - Agoda cho Le Binh 5000001_ZZ0000',
    'Re: New Booking - Agoda cho Le Binh 5000001_ZZ0000',
    '',
  ])('tiêu đề "%s" không phải đơn mới', (subject) => {
    expect(
      failure(AGODA.replace(/^Subject: .*$/m, `Subject: ${subject}`)),
    ).toBe('not_new_booking');
  });

  it.each([
    ['thiếu mã đơn', 'Mã đặt phòng: 5000001_ZZ0000\n', ''],
    ['thiếu số phòng', '2 khách . 1 phòng . 1 đêm\n', ''],
    ['thiếu hạng phòng', '\nStandard\n', '\n'],
    ['gói giá không khớp', '\tSTD - AGODA', '\tKHAC'],
    ['ghi chú của khách giả nhãn', 'Benefits:', 'x\nChi tiết\nBenefits:'],
    ['ngày không có thật', ', 11 tháng 12', ', 32 tháng 12'],
  ])('%s: xem tay', (_, from, to) => {
    expect(failure(edited(AGODA, from, to))).toBe('unexpected_format');
  });

  it('ghi chú phòng tràn xuống dòng sau: không lấy ghi chú làm tên hạng', () => {
    const text = edited(
      CTRIP,
      'Ghi chú:\nStandard',
      'Ghi chú:\nTầng cao\nStandard',
    );
    expect(failure(text)).toBe('unexpected_format');
  });

  it('gói giá đổi giữa các đêm: xem tay', () => {
    const text = edited(
      CTRIP,
      '12 tháng 11, 2026\tSTD - CTRIP',
      '12 tháng 11, 2026\tPROMO - CTRIP',
    );
    expect(failure(text)).toBe('unexpected_format');
  });

  it('tiêu đề dài bất thường: bỏ ngay, không chạy lâu', () => {
    const subject = `New Booking - x${' cho'.repeat(60_000)}!`;
    const started = performance.now();
    expect(failure(`Subject: ${subject}\n\nx`)).toBe('not_new_booking');
    expect(performance.now() - started).toBeLessThan(1000);
  });

  it.each([
    ['mã khác tiêu đề', 'phòng: 5000002_ZZ0000', 'phòng: 5000003_ZZ0000'],
    ['lệch số phòng', '. 2 phòng .', '. 3 phòng .'],
    ['lệch số đêm', '. 2 đêm', '. 3 đêm'],
    ['đêm nằm ngoài kỳ ở', '12 tháng 11, 2026\t', '14 tháng 11, 2026\t'],
  ])('%s: xem tay', (_, from, to) => {
    expect(failure(edited(CTRIP, from, to))).toBe('inconsistent');
  });

  it.each([
    ['tổng không khớp', 'Tổng tiền:\n700.000', 'Tổng tiền:\n690.000'],
    ['giá đêm không khớp tạm tính', 'AGODA\n700.000', 'AGODA\n600.000'],
    ['giá đêm không đọc được', 'AGODA\n700.000 VND', 'AGODA\n30 USD'],
    ['thiếu hoa hồng', 'Hoa hồng:', 'Khác:'],
  ])('%s: vẫn ra đơn, không đoán tiền', (_, from, to) => {
    const parsed = booking(edited(AGODA, from, to));
    expect(parsed.rooms).toHaveLength(1);
    expect(parsed.amounts).toBeNull();
  });
});
