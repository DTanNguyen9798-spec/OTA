import { platformCommandSchema } from './platform.schemas.js';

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
