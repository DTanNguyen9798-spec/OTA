import {
  guestLookupSchema,
  lookupKinds,
  lookupTerms,
  normalizePhone,
} from './guest-lookup.schemas.js';

describe('guestLookupSchema', () => {
  it('cat khoang trang, gioi han do dai, loi khong nhac lai gia tri', () => {
    expect(guestLookupSchema.parse({ query: '  Gau Truc ' })).toEqual({
      query: 'Gau Truc',
    });
    for (const body of [
      { query: 'a' },
      { query: ' ' },
      { query: 'x'.repeat(51) },
      { query: 5 },
      {},
      { query: 'abc', extra: 1 },
    ]) {
      const result = guestLookupSchema.safeParse(body);
      expect(result.success).toBe(false);
      expect(JSON.stringify(result.error)).not.toContain('xxxxx');
    }
  });
});

describe('lookupTerms', () => {
  it('CCCD 12 so: thu ca giay to va dien thoai', () => {
    expect(lookupTerms('0790 9000 1234')).toEqual({
      document: '079090001234',
      phone: '079090001234',
      nickname: '0790 9000 1234',
    });
  });

  it('ho chieu: chu hoa, khong phai dien thoai', () => {
    expect(lookupTerms('c1234567')).toMatchObject({
      document: 'C1234567',
      phone: null,
    });
  });

  it('dien thoai co +84, dau cham: chuan ve 0...', () => {
    expect(lookupTerms('+84 901.234.567')).toMatchObject({
      phone: '0901234567',
    });
    expect(normalizePhone('84901234567')).toBe('0901234567');
    // Số trong nước đầu 0 giữ nguyên.
    expect(normalizePhone('0901234567')).toBe('0901234567');
  });

  it('dau 0084 chuan ve 0 nhu +84; sai so chu so thi giu nguyen', () => {
    for (const query of ['0084 901 234 567', '0084-901.234.567']) {
      expect(lookupTerms(query)).toMatchObject({ phone: '0901234567' });
    }
    for (const digits of [
      '008490123456',
      '00849012345678',
      '084901234567',
      '00084901234567',
      '0085901234567',
    ]) {
      expect(normalizePhone(digits)).toBe(digits);
    }
  });

  it('may ban +84/84/0084 2x + 8 so chuan ve 02x; sai dau hoac so chu so thi giu nguyen', () => {
    for (const query of [
      '+84 28 3822 1234',
      '84 28 3822 1234',
      '0084 (28) 3822.1234',
      '028 3822 1234',
    ]) {
      expect(lookupTerms(query)).toMatchObject({ phone: '02838221234' });
    }
    for (const digits of [
      // 10 chữ số sau mã nước nhưng không bắt đầu bằng 2.
      '843838221234',
      '00849838221234',
      // Thừa một chữ số.
      '8428382212345',
      '008428382212345',
      // Đầu 0 thừa, thiếu.
      '0842838221234',
      '000842838221234',
    ]) {
      expect(normalizePhone(digits)).toBe(digits);
    }
  });

  it('biet danh chi co chu: khong thu giay to, dien thoai', () => {
    const terms = lookupTerms('Gau Truc');
    expect(terms).toEqual({
      document: null,
      phone: null,
      nickname: 'Gau Truc',
    });
    expect(lookupKinds(terms)).toEqual(['nickname']);
  });

  it('so qua ngan khong thu dien thoai, giay to', () => {
    expect(lookupTerms('12345')).toMatchObject({ document: null, phone: null });
  });
});
