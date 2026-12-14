import { readNoShowLimit } from './guest-no-show.js';

describe('ngưỡng chặn không đến', () => {
  it('mặc định 2 lần trong 90 ngày', () => {
    expect(readNoShowLimit({})).toEqual({ count: 2, days: 90 });
    expect(
      readNoShowLimit({ GUEST_NO_SHOW_LIMIT: ' ', GUEST_NO_SHOW_DAYS: '' }),
    ).toEqual({ count: 2, days: 90 });
  });

  it('chỉnh bằng biến môi trường, 0 lần là tắt', () => {
    expect(
      readNoShowLimit({ GUEST_NO_SHOW_LIMIT: '3', GUEST_NO_SHOW_DAYS: '30' }),
    ).toEqual({ count: 3, days: 30 });
    expect(readNoShowLimit({ GUEST_NO_SHOW_LIMIT: '0' }).count).toBe(0);
  });

  it('sai dạng thì báo lỗi, không lặng lẽ dùng mặc định', () => {
    for (const env of [
      { GUEST_NO_SHOW_LIMIT: '-1' },
      { GUEST_NO_SHOW_LIMIT: '1.5' },
      { GUEST_NO_SHOW_LIMIT: 'hai' },
      { GUEST_NO_SHOW_DAYS: '0' },
    ]) {
      expect(() => readNoShowLimit(env)).toThrow();
    }
  });

  it('số ngày tối đa 3650', () => {
    expect(readNoShowLimit({ GUEST_NO_SHOW_DAYS: '3650' }).days).toBe(3650);
    for (const days of ['3651', '99999999999999999999']) {
      expect(() => readNoShowLimit({ GUEST_NO_SHOW_DAYS: days })).toThrow();
    }
  });
});
