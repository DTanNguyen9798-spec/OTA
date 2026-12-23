import { loginSource, network } from './login-source.js';

describe('địa chỉ mạng để đếm sai mật khẩu', () => {
  it('IPv4 giữ nguyên, IPv4 ánh xạ tính như IPv4', () => {
    expect(network('203.0.113.7')).toBe('203.0.113.7');
    expect(network('::ffff:203.0.113.7')).toBe('203.0.113.7');
  });

  it('IPv6 gộp theo /64, bỏ zone', () => {
    expect(network('2001:db8:1:2::1')).toBe(network('2001:db8:1:2:ffff::9'));
    expect(network('2001:db8:1:2::1')).not.toBe(network('2001:db8:1:3::1'));
    expect(network('fe80::1%eth0')).toBe(network('fe80::2'));
  });

  it('không biết địa chỉ thì dùng chung một khoá; bản băm không chứa IP', () => {
    expect(network(undefined)).toBe('unknown');
    expect(network('rác')).toBe('unknown');
    const key = loginSource('st-1', '203.0.113.7');
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(key).not.toBe(loginSource('st-2', '203.0.113.7'));
  });
});
