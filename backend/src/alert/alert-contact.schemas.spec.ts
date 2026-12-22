import {
  createAlertContactSchema,
  vietnamMobileSchema,
} from './alert-contact.schemas.js';

describe('vietnamMobileSchema', () => {
  it.each([
    ['0901234567', '+84901234567'],
    ['090 123 4567', '+84901234567'],
    ['090.123.4567', '+84901234567'],
    ['(+84) 90-123-4567', '+84901234567'],
    ['84389999888', '+84389999888'],
    ['+84 5 9999 8888', '+84599998888'],
  ])('%s -> %s', (input, expected) => {
    expect(vietnamMobileSchema.parse(input)).toBe(expected);
  });

  it.each([
    '02838123456',
    '090123456',
    '09012345678',
    '+1 415 555 0100',
    'abc',
  ])('tu choi %s, loi khong nhac lai so', (input) => {
    const result = vietnamMobileSchema.safeParse(input);
    expect(result.success).toBe(false);
    expect(JSON.stringify(result.error)).not.toContain(input);
  });
});

describe('createAlertContactSchema', () => {
  it('nhan khong duoc chua so dien thoai', () => {
    expect(
      createAlertContactSchema.safeParse({
        label: 'Quay 0901234567',
        phone: '0901234567',
      }).success,
    ).toBe(false);
    expect(
      createAlertContactSchema.parse({ label: ' Quầy ', phone: '0901234567' }),
    ).toEqual({ label: 'Quầy', phone: '+84901234567' });
  });

  it.each([
    'Quầy ０９０１２３４５６７',
    '０９０-１２３-４５６７',
    'Quầy 0９0１2３4５6',
  ])('nhan co so dien thoai toan kho %s thi tu choi', (label) => {
    expect(
      createAlertContactSchema.safeParse({ label, phone: '0901234567' })
        .success,
    ).toBe(false);
  });

  it('nhan co it chu so toan kho thi giu nguyen, khong doi sang NFKC', () => {
    expect(
      createAlertContactSchema.parse({
        label: 'Quầy ０１２３４５６７',
        phone: '0901234567',
      }).label,
    ).toBe('Quầy ０１２３４５６７');
  });

  it('khong nhan truong la', () => {
    expect(
      createAlertContactSchema.safeParse({
        label: 'Quay',
        phone: '0901234567',
        isActive: false,
      }).success,
    ).toBe(false);
  });
});
