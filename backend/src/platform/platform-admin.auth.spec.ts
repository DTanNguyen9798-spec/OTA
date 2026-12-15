import { Controller, ExecutionContext, Get } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import {
  AuthenticationError,
  AuthenticationRegistry,
} from '@nestjs/authentication';
import {
  PlatformAdminAuth,
  PlatformAdminRoute,
} from './platform-admin.auth.js';
import type { PlatformSessionService } from './platform-session.service.js';
import type { PlatformAdmin } from './platform.types.js';

@Controller('platform/x')
@PlatformAdminRoute()
class PlatformRoutes {
  @Get()
  handler() {}
}

@Controller('x')
class HotelRoutes {
  @Get()
  handler() {}
}

const admin: PlatformAdmin = {
  kind: 'platform_admin',
  id: 'a',
  code: 'QTHT',
  displayName: 'Quản trị',
  sessionId: 's',
};

const contextFor = (
  routes: typeof PlatformRoutes | typeof HotelRoutes,
  authorization?: string,
) =>
  ({
    getType: () => 'http',
    getHandler: () => routes.prototype.handler,
    getClass: () => routes,
    switchToHttp: () => ({
      getRequest: () => ({
        headers: authorization ? { authorization } : {},
      }),
    }),
  }) as unknown as ExecutionContext;

const setup = (found: PlatformAdmin | null) => {
  const findAdmin = vi.fn().mockResolvedValue(found);
  const registry = { registerProvider: vi.fn() };
  const auth = new PlatformAdminAuth(
    { findAdmin } as unknown as PlatformSessionService,
    new Reflector(),
    registry as unknown as AuthenticationRegistry,
  );
  return { auth, findAdmin, registry };
};

describe('PlatformAdminAuth', () => {
  it('tự đăng ký với registry', () => {
    const { auth, registry } = setup(admin);
    expect(registry.registerProvider).toHaveBeenCalledWith(auth, { order: 1 });
  });

  it('route khách sạn: luôn null, không tra token', async () => {
    const { auth, findAdmin } = setup(admin);
    await expect(
      auth.authenticate(contextFor(HotelRoutes, 'Bearer pa_abc')),
    ).resolves.toBeNull();
    expect(findAdmin).not.toHaveBeenCalled();
  });

  it('route hệ thống không có token: null (guard trả 401)', async () => {
    const { auth } = setup(admin);
    await expect(
      auth.authenticate(contextFor(PlatformRoutes)),
    ).resolves.toBeNull();
  });

  it('route hệ thống, token đúng: trả người quản trị', async () => {
    const { auth, findAdmin } = setup(admin);
    await expect(
      auth.authenticate(contextFor(PlatformRoutes, 'Bearer pa_abc')),
    ).resolves.toEqual({ user: admin });
    expect(findAdmin).toHaveBeenCalledWith('pa_abc');
  });

  it('route hệ thống, token sai (kể cả token nhân viên): lỗi xác thực', async () => {
    const { auth } = setup(null);
    await expect(
      auth.authenticate(contextFor(PlatformRoutes, 'Bearer token-nhan-vien')),
    ).rejects.toBeInstanceOf(AuthenticationError);
  });
});
