import {
  DEFAULT_OVERSTAY_HOLD_MINUTES,
  readOverstayHoldMinutes,
} from './overstay.js';

describe('readOverstayHoldMinutes', () => {
  it('bỏ trống thì dùng mặc định 30 phút', () => {
    expect(readOverstayHoldMinutes({})).toBe(DEFAULT_OVERSTAY_HOLD_MINUTES);
    expect(readOverstayHoldMinutes({ OVERSTAY_HOLD_MINUTES: '  ' })).toBe(30);
  });

  it('nhận số nguyên từ 0 đến 1440', () => {
    expect(readOverstayHoldMinutes({ OVERSTAY_HOLD_MINUTES: '0' })).toBe(0);
    expect(readOverstayHoldMinutes({ OVERSTAY_HOLD_MINUTES: ' 60 ' })).toBe(60);
    expect(readOverstayHoldMinutes({ OVERSTAY_HOLD_MINUTES: '1440' })).toBe(
      1440,
    );
  });

  it.each(['-1', '1441', '30.5', 'abc', '1e2'])(
    'sai dạng (%s) thì báo lỗi, không lặng lẽ dùng mặc định',
    (raw) => {
      expect(() =>
        readOverstayHoldMinutes({ OVERSTAY_HOLD_MINUTES: raw }),
      ).toThrow(/OVERSTAY_HOLD_MINUTES/);
    },
  );
});
