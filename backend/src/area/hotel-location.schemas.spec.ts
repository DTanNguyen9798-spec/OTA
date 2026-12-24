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
