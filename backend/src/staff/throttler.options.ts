import type { ThrottlerModuleOptions } from '@nestjs/throttler';
import { network } from './login-source.js';

/**
 * Giới hạn theo địa chỉ mạng cho đăng nhập và API app Khách. Cả quầy chung một IP nên để
 * rộng; chặn dò mật khẩu từng tài khoản do AuthService lo. IPv6 đếm theo /64 (xem network):
 * đếm theo từng địa chỉ thì một máy đổi địa chỉ là vượt được giới hạn.
 */
export const THROTTLER_OPTIONS = {
  throttlers: [{ ttl: 60_000, limit: 20 }],
  getTracker: (req: { ip?: string }) => network(req.ip),
} satisfies ThrottlerModuleOptions;
