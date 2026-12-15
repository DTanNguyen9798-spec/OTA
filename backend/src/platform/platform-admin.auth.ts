import {
  applyDecorators,
  ExecutionContext,
  Injectable,
  SetMetadata,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import {
  Authenticate,
  AuthenticationError,
  AuthenticationProvider,
  AuthenticationRegistry,
} from '@nestjs/authentication';
import { PlatformSessionService } from './platform-session.service.js';
import type { PlatformAdmin } from './platform.types.js';

const PLATFORM_ROUTE = 'platform:route';

/**
 * `Authorization: Bearer pa_...`, chỉ trên route đánh dấu `@PlatformAdminRoute()`.
 * Route khác: trả null (coi như không có), để không bao giờ đưa người quản trị hệ thống
 * vào route của khách sạn.
 */
@Injectable()
export class PlatformAdminAuth extends AuthenticationProvider<PlatformAdmin> {
  constructor(
    private readonly sessions: PlatformSessionService,
    private readonly reflector: Reflector,
    registry: AuthenticationRegistry,
  ) {
    super();
    // Sau StaffSessionAuth (order 0). Thứ tự không quyết định gì: trên route hệ thống chỉ
    // provider này chạy, trên route khác nó luôn trả null.
    registry.registerProvider(this, { order: 1 });
  }

  async authenticate(context: ExecutionContext) {
    const isPlatformRoute = this.reflector.getAllAndOverride<boolean>(
      PLATFORM_ROUTE,
      [context.getHandler(), context.getClass()],
    );
    if (!isPlatformRoute) return null;
    const header = this.header(context, 'authorization') ?? '';
    const token = /^Bearer +(\S+)$/i.exec(header)?.[1];
    if (!token) return null;
    const admin = await this.sessions.findAdmin(token);
    if (!admin) throw new AuthenticationError('Phiên đăng nhập không hợp lệ');
    return { user: admin };
  }

  challenge() {
    return 'Bearer';
  }
}

/**
 * Route chỉ dành cho quản trị toàn hệ thống: chỉ `PlatformAdminAuth` được xác thực (token
 * nhân viên khách sạn coi như không có, 401). Vẫn phải khai quyền bằng
 * `@Can(PlatformPolicy, ...)`.
 */
export const PlatformAdminRoute = () =>
  applyDecorators(
    SetMetadata(PLATFORM_ROUTE, true),
    Authenticate({ providers: [PlatformAdminAuth] }),
  );
