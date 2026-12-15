import { CLEANING_MINUTES_LIMITS, updateCleaningSchema } from './cleaning.js';

describe('CLEANING_MINUTES_LIMITS', () => {
  it('dung khoang nhu CHECK cua database', () => {
    expect(CLEANING_MINUTES_LIMITS).toEqual({ min: 0, max: 1440 });
  });
});

describe('updateCleaningSchema', () => {
  it.each([0, 15, 30, 1440])('nhan %i', (value) => {
    expect(updateCleaningSchema.parse({ cleaningMinutes: value })).toEqual({
      cleaningMinutes: value,
    });
  });

  it.each([
    ['am', -1],
    ['qua 24 gio', 1441],
    ['so le', 10.5],
    ['chuoi so', '30'],
    ['null', null],
    ['NaN', Number.NaN],
    ['Infinity', Number.POSITIVE_INFINITY],
    ['boolean', true],
  ])('tu choi %s', (_, value) => {
    expect(
      updateCleaningSchema.safeParse({ cleaningMinutes: value }).success,
    ).toBe(false);
  });

  it('loi bao dung thong bao va truong', () => {
    const result = updateCleaningSchema.safeParse({ cleaningMinutes: 2000 });
    expect(result.error?.issues[0]?.message).toBe(
      'Phút dọn phòng từ 0 đến 1440',
    );
    expect(result.error?.issues[0]?.path).toEqual(['cleaningMinutes']);
  });

  it.each([
    ['rong', {}],
    ['truong la', { cleaningMinutes: 10, hotelId: 'x' }],
    ['null', null],
    ['mang', []],
    ['so', 10],
  ])('tu choi than: %s', (_, body) => {
    expect(updateCleaningSchema.safeParse(body).success).toBe(false);
  });
});
