import { createHash } from 'node:crypto';
import { isIPv4, isIPv6 } from 'node:net';
import { ipv6Bytes } from '../trust-proxy.config.js';

/**
 * Khoá đếm sai mật khẩu theo địa chỉ mạng (câu 76). IPv6 gộp theo /64 vì một máy tự đổi được
 * địa chỉ trong dải đó; IPv4 ánh xạ trong IPv6 tính như IPv4. Trả bản băm kèm mã nhân viên
 * để bảng đếm không hiện IP. Không biết địa chỉ thì dùng chung một khoá.
 */
export function loginSource(staffId: string, ip: string | undefined): string {
  return createHash('sha256')
    .update(`${staffId}|${network(ip)}`)
    .digest('hex');
}

export function network(ip: string | undefined): string {
  const address = ip?.split('%')[0] ?? '';
  if (isIPv4(address)) return address;
  if (!isIPv6(address)) return 'unknown';
  const bytes = ipv6Bytes(address);
  const mapped =
    bytes.slice(0, 10).every((b) => b === 0) &&
    bytes[10] === 0xff &&
    bytes[11] === 0xff;
  return mapped
    ? bytes.slice(12).join('.')
    : `${Buffer.from(bytes.slice(0, 8)).toString('hex')}/64`;
}
