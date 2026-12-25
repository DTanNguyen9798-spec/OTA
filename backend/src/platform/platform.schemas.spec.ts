import {
  platformCommandInput,
  platformCommandSchema,
} from './platform.schemas.js';

describe('platformCommandInput', () => {
  const parse = (...args: string[]) =>
    platformCommandSchema.safeParse(platformCommandInput(args));

  it('hotel create: mã viết hoa, tên bỏ khoảng trắng thừa', () => {
    expect(parse('hotel', 'create', 'ksb', ' Khách sạn B ').data).toEqual({
      command: 'hotel',
      action: 'create',
      code: 'KSB',
      name: 'Khách sạn B',
    });
  });

  it('grant và revoke giữ nguyên cách đọc tham số', () => {
    expect(parse('grant', 'QTHT', 'Chủ').data).toEqual({
      command: 'grant',
      code: 'QTHT',
      displayName: 'Chủ',
    });
    expect(parse('revoke', 'QTHT').data).toEqual({
      command: 'revoke',
      code: 'QTHT',
    });
  });

  it.each([
    [['hotel']],
    [['hotel', 'create', 'KSB']],
    [['hotel', 'create', '1KS', 'B']],
    [['hotel', 'create', 'KSB', ' ']],
    [['hotel', 'delete', 'KSB', 'B']],
    // Quên ngoặc kép quanh tên.
    [['hotel', 'create', 'KSB', 'Khach', 'san', 'B']],
  ])('từ chối %j', (args) => {
    expect(parse(...args).success).toBe(false);
  });
});

describe('platformCommandSchema', () => {
  it('grant: mã viết hoa, tên bỏ khoảng trắng thừa', () => {
    expect(
      platformCommandSchema.parse({
        command: 'grant',
        code: ' qtht ',
        displayName: ' Chủ dự án ',
      }),
    ).toEqual({ command: 'grant', code: 'QTHT', displayName: 'Chủ dự án' });
  });

  it('revoke chỉ cần mã', () => {
    expect(
      platformCommandSchema.parse({ command: 'revoke', code: 'qtht' }),
    ).toEqual({ command: 'revoke', code: 'QTHT' });
  });

  it.each([
    [{ command: 'grant', code: 'QTHT' }],
    [{ command: 'grant', code: 'Q', displayName: 'X' }],
    [{ command: 'grant', code: '1QT', displayName: 'X' }],
    [{ command: 'grant', code: 'QTHT', displayName: '  ' }],
    [{ command: 'grant', code: 'QTHT', displayName: 'X', password: 'x' }],
    [{ command: 'revoke' }],
    [{ command: 'delete', code: 'QTHT' }],
    [{}],
  ])('từ chối %j', (input) => {
    expect(platformCommandSchema.safeParse(input).success).toBe(false);
  });
});
