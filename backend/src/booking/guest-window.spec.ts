import { isGuestWindow } from './guest-window.js';
import type { StayType } from './booking.service.js';

const ZONE = 'Asia/Ho_Chi_Minh';
const at = (time: string) => new Date(`2027-01-${time}:00+07:00`);
const check = (type: StayType, from: string, to: string, now = '10T09:00') =>
  isGuestWindow(type, at(from), at(to), at(now), ZONE);

describe('khung giờ khách tự đặt', () => {
  it('theo giờ: bước 30 phút, trọn giờ, từ 1 đến 8 tiếng', () => {
    expect(check('hour', '10T14:30', '10T16:30')).toBe(true);
    expect(check('hour', '10T23:00', '11T07:00')).toBe(true);
    expect(check('hour', '10T14:00', '10T23:00')).toBe(false);
    expect(check('hour', '10T14:15', '10T16:15')).toBe(false);
    expect(check('hour', '10T14:00', '10T15:30')).toBe(false);
    expect(check('hour', '10T14:00', '10T14:00')).toBe(false);
  });

  it('không đặt giờ đã qua, chỉ bù 5 phút trễ mạng', () => {
    expect(check('hour', '10T09:00', '10T10:00', '10T09:05')).toBe(true);
    expect(check('hour', '10T09:00', '10T10:00', '10T09:06')).toBe(false);
  });

  it('đặt trước 3 ngày, tính cả hôm nay', () => {
    expect(check('hour', '12T23:00', '13T00:00')).toBe(true);
    expect(check('hour', '13T00:00', '13T01:00')).toBe(false);
  });

  it('qua đêm: vào từ 22:00 tới 03:00, ra đúng 12:00', () => {
    expect(check('night', '10T22:00', '11T12:00')).toBe(true);
    expect(check('night', '11T03:00', '11T12:00')).toBe(true);
    // Đêm hôm qua vẫn đặt được sau nửa đêm.
    expect(check('night', '10T01:30', '10T12:00', '10T01:10')).toBe(true);
    expect(check('night', '10T21:30', '11T12:00')).toBe(false);
    expect(check('night', '11T03:30', '11T12:00')).toBe(false);
    expect(check('night', '10T22:00', '11T11:00')).toBe(false);
    expect(check('night', '10T22:00', '12T12:00')).toBe(false);
  });

  it('theo ngày: vào từ 14:00 tới 03:00, ra 12:00 hôm sau', () => {
    expect(check('day', '10T14:00', '11T12:00')).toBe(true);
    expect(check('day', '11T03:00', '11T12:00')).toBe(true);
    expect(check('day', '10T13:30', '11T12:00')).toBe(false);
    expect(check('day', '10T14:00', '12T12:00')).toBe(false);
  });

  it('tính theo giờ của khách sạn, không theo cách ghi múi giờ', () => {
    expect(
      isGuestWindow(
        'night',
        new Date('2027-01-10T15:00:00Z'),
        new Date('2027-01-11T05:00:00Z'),
        at('10T09:00'),
        ZONE,
      ),
    ).toBe(true);
  });
});
