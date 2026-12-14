import {
  ExecutionContext,
  ForbiddenException,
  Injectable,
  SetMetadata,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import {
  AuthenticationError,
  AuthenticationProvider,
  AuthenticationRegistry,
} from '@nestjs/authentication';
import { SessionService } from './session.service.js';
import type { StaffUser } from './staff.types.js';

const ALLOW_TEMPORARY = 'staff:allow-temporary-password';

/** Route dùng được khi chưa đổi mật khẩu tạm. Mọi route khác trả 403. */
export const AllowTemporaryPassword = () => SetMetadata(ALLOW_TEMPORARY, true);

/** `Authorization: Bearer <token>`. */
@Injectable()
export class StaffSessionAuth extends AuthenticationProvider<StaffUser> {
  constructor(
    private readonly sessions: SessionService,
    private readonly reflector: Reflector,
    registry: AuthenticationRegistry,
  ) {
    super();
    registry.registerProvider(this);
  }

  async authenticate(context: ExecutionContext) {
    const header = this.header(context, 'authorization') ?? '';
    const token = /^Bearer +(\S+)$/i.exec(header)?.[1];
    if (!token) return null;
    const user = await this.sessions.findUser(token);
    if (!user) throw new AuthenticationError('Phiên đăng nhập không hợp lệ');
    if (
      user.mustChangePassword &&
      !this.reflector.getAllAndOverride<boolean>(ALLOW_TEMPORARY, [
        context.getHandler(),
        context.getClass(),
      ])
    ) {
      throw new ForbiddenException({
        statusCode: 403,
        message: 'Hãy đổi mật khẩu tạm trước khi dùng tiếp',
        errorCode: 'password_change_required',
      });
    }
    return { user };
  }

  challenge() {
    return 'Bearer';
  }
}
