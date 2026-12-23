import { readIntakeAccount } from './intake.config.js';

const read = (user?: string, password?: string) =>
  readIntakeAccount({
    INTAKE_IMAP_USER: user,
    INTAKE_IMAP_PASSWORD: password,
  });

describe('readIntakeAccount', () => {
  it('trống cả hai thì tắt, không báo lỗi', () => {
    expect(read()).toEqual({ account: null });
    expect(read(' ', '')).toEqual({ account: null });
  });

  it('bỏ dấu cách trong mật khẩu ứng dụng, địa chỉ về chữ thường', () => {
    expect(read(' He.Thong@Gmail.com ', 'abcd efgh')).toEqual({
      account: { user: 'he.thong@gmail.com', password: 'abcdefgh' },
    });
  });

  it('thiếu một trong hai hoặc địa chỉ sai thì tắt, lời báo không lộ giá trị', () => {
    for (const [user, password] of [
      ['he.thong@gmail.com', ''],
      ['', 'bi-mat'],
      ['hethong', 'bi-mat'],
      ['he.thong+mau@gmail.com', 'bi-mat'],
    ]) {
      const { account, problem } = read(user, password);
      expect(account).toBeNull();
      expect(problem).toBeTruthy();
      expect(problem).not.toMatch(/bi-mat|thong@|hethong|mau/);
    }
  });
});
