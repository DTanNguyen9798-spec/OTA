import { vi } from 'vitest';
import {
  missingFields,
  normalizeProfile,
  stayGuestProfileSchema,
} from './stay-guest.schemas.js';

const parse = (body: unknown) => stayGuestProfileSchema.safeParse(body);

describe('stayGuestProfileSchema', () => {
  it('chuan hoa: chu hoa ma giay to, quoc tich; chuoi rong la bo trong', () => {
    const result = parse({
      fullName: '  Khách  ',
      documentNumber: 'c1234567',
      nationality: 'vn',
      phone: '   ',
    });
    expect(result.success).toBe(true);
    const profile = normalizeProfile(result.data!);
    expect(profile).toMatchObject({
      fullName: 'Khách',
      documentNumber: 'C1234567',
      nationality: 'VN',
      phone: null,
    });
    expect(missingFields(profile)).toEqual([
      'birthDate',
      'gender',
      'documentType',
      'address',
      'phone',
    ]);
  });

  it.each([
    { birthDate: '1990-02-30' },
    { birthDate: '17/05/1990' },
    { birthDate: '1899-12-31' },
    { gender: 'other' },
    { documentType: 'cmnd' },
    { nationality: 'VNM' },
    { fullName: 'x'.repeat(101) },
    { extra: 'khong nhan truong la' },
  ])('tu choi %o', (body) => {
    expect(parse(body).success).toBe(false);
  });

  it('ngay sinh so voi hom nay theo gio Viet Nam, khong theo UTC', () => {
    vi.useFakeTimers({ now: new Date('2026-12-31T23:00:00Z') }); // 06:00 01/01 VN
    try {
      expect(parse({ birthDate: '2027-01-01' }).success).toBe(true);
      expect(parse({ birthDate: '2027-01-02' }).success).toBe(false);
    } finally {
      vi.useRealTimers();
    }
  });

  it('khong gui gi cung hop le, thieu moi truong', () => {
    const result = parse({});
    expect(result.success).toBe(true);
    expect(missingFields(normalizeProfile(result.data!))).toHaveLength(8);
  });
});
