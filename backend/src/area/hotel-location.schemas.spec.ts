import { describe, expect, it } from 'vitest';
import { hotelLocationSchema } from './hotel-location.schemas.js';

const spot = { lat: 10.5, lng: 106.5 };
const parse = (address?: unknown) =>
  hotelLocationSchema.parse({ ...spot, address }).address;

describe('hotelLocationSchema: dia chi', () => {
  it('cat khoang trang, rong hoac null la xoa, khong gui thi giu', () => {
    expect(parse('  1 Duong Mau ')).toBe('1 Duong Mau');
    expect(parse('   ')).toBeNull();
    expect(parse(null)).toBeNull();
    expect(hotelLocationSchema.parse(spot).address).toBeUndefined();
  });

  it('tu choi qua 300 ky tu, xuong dong, khong phai chu', () => {
    for (const address of ['x'.repeat(301), 'a\nb', 'a\u2028b', 1]) {
      expect(hotelLocationSchema.safeParse({ ...spot, address }).success).toBe(
        false,
      );
    }
  });
});

describe('hotelLocationSchema: so dien thoai', () => {
  const phone = (value: unknown) =>
    hotelLocationSchema.safeParse({ phone: value });

  it.each([
    ['0901 234 567', '0901234567'],
    ['+84 901.234.567', '0901234567'],
    ['0084901234567', '0901234567'],
    ['84901234567', '0901234567'],
    ['(028) 3822-1234', '02838221234'],
    ['+84 (0)28 3822 1234', '02838221234'],
    ['+84 28 3822 1234', '02838221234'],
    ['0254 3822 123', '02543822123'],
    ['1900 1234', '19001234'],
    ['1800-1234-56', '1800123456'],
  ])('%s luu thanh %s', (typed, stored) => {
    expect(phone(typed).data).toEqual({ phone: stored });
  });

  it('rong hoac null la xoa, khong gui thi giu', () => {
    expect(phone('  ').data).toEqual({ phone: null });
    expect(phone(null).data).toEqual({ phone: null });
    expect(phone('---').success).toBe(false);
    expect(phone('()').success).toBe(false);
    expect(hotelLocationSchema.parse({ address: 'x' })).not.toHaveProperty(
      'phone',
    );
  });

  it.each([
    '0123456789', // đầu số di động cũ
    '090123456',
    '09012345678',
    '0283822123',
    '190012345',
    '19001234567',
    '+84 1900 1234',
    '+1 202 555 0100',
    '0901234567 máy lẻ 1',
    '*100#',
    '113',
    '0901234567\n0901234568',
    901234567,
  ])('tu choi %s', (typed) => {
    expect(phone(typed).success).toBe(false);
  });
});

describe('hotelLocationSchema: toa do', () => {
  it('ca cap vang mat la giu nguyen, ca cap null la xoa', () => {
    expect(hotelLocationSchema.parse({ address: 'x' })).toEqual({
      address: 'x',
    });
    expect(hotelLocationSchema.parse({ lat: null, lng: null })).toEqual({
      lat: null,
      lng: null,
    });
  });

  it('tu choi chi co mot nua cap', () => {
    for (const body of [
      { lat: 10 },
      { lng: 106 },
      { lat: null },
      { lng: null },
      { lat: 10, lng: null },
    ]) {
      expect(hotelLocationSchema.safeParse(body).success).toBe(false);
    }
  });
});
