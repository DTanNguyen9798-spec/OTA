import { readMaxUpcoming } from './guest-booking-limit.js';

describe('giới hạn đơn chưa nhận phòng của một máy', () => {
  it('mặc định 3, chỉnh được, 0 là tắt, sai dạng thì báo lỗi', () => {
    expect(readMaxUpcoming({})).toBe(3);
    expect(readMaxUpcoming({ GUEST_MAX_UPCOMING_BOOKINGS: '5' })).toBe(5);
    expect(readMaxUpcoming({ GUEST_MAX_UPCOMING_BOOKINGS: '0' })).toBe(0);
    for (const value of ['-1', '1.5', 'ba']) {
      expect(() =>
        readMaxUpcoming({ GUEST_MAX_UPCOMING_BOOKINGS: value }),
      ).toThrow('GUEST_MAX_UPCOMING_BOOKINGS');
    }
  });
});
