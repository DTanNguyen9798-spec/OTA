import {
  Controller,
  Get,
  HttpCode,
  Injectable,
  Post,
  UnauthorizedException,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformAdminRow } from './lock-platform-actor.js';
import { PlatformAdminRoute } from './platform-admin.auth.js';
import { PlatformAuditService } from './platform-audit.service.js';
import { PlatformSessionService } from './platform-session.service.js';
import { PlatformPolicy } from './platform.policy.js';
import type { PlatformAdmin } from './platform.types.js';

/** Người quản trị hệ thống đang đăng nhập, cho web quản trị. Không trả id phiên. */
export interface PlatformAdminView {
  code: string;
  displayName: string;
  expiresAt: Date;
}

@Injectable()
export class PlatformAuthService {
  constructor(
    private readonly db: DatabaseService,
    private readonly sessions: PlatformSessionService,
    private readonly audit: PlatformAuditService,
  ) {}

  async me(admin: PlatformAdmin): Promise<PlatformAdminView> {
    const expiresAt = await this.sessions.expiresAt(admin.sessionId);
    // Phiên vừa hết hạn hoặc bị thu hồi giữa lúc xác thực và lúc đọc.
    if (!expiresAt) throw new UnauthorizedException();
    return { code: admin.code, displayName: admin.displayName, expiresAt };
  }

  /** Thu hồi đúng phiên đang dùng, ghi nhật ký hệ thống. Gọi lại lần nữa thì không ghi. */
  async logout(admin: PlatformAdmin): Promise<void> {
    await this.db.transaction(async (tx) => {
      // Khoá người trước phiên như grant/revoke: ngược lại thì khoá ngoại của nhật ký chờ
      // grant trong lúc grant chờ phiên này. Phiên vừa bị thu hồi thì coi như đã đăng xuất.
      await lockPlatformAdminRow(tx, admin.id);
      if (!(await this.sessions.revoke(tx, admin.sessionId))) return;
      await this.audit.record(tx, {
        actorId: admin.id,
        action: 'platform_admin.logged_out',
      });
    });
  }
}

/**
 * Đăng nhập web quản trị: token lấy từ `npm run platform:admin grant`, không có mật khẩu.
 * Web gọi `GET /platform/me` để kiểm token, `POST /platform/logout` để bỏ token.
 */
@Controller('platform')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'useOwnSession')
export class PlatformAuthController {
  constructor(private readonly auth: PlatformAuthService) {}

  @Get('me')
  me(@CurrentUser() admin: PlatformAdmin) {
    return this.auth.me(admin);
  }

  @Post('logout')
  @HttpCode(204)
  async logout(@CurrentUser() admin: PlatformAdmin): Promise<void> {
    await this.auth.logout(admin);
  }
}
