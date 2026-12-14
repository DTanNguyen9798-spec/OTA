import { Module } from '@nestjs/common';
import { ThrottlerModule } from '@nestjs/throttler';
import { AuditModule } from '../audit/audit.module.js';
import { AuthController } from './auth.controller.js';
import { AuthService } from './auth.service.js';
import { SessionService } from './session.service.js';
import { StaffSessionAuth } from './staff-session.auth.js';
import { AuditController, StaffController } from './staff.controller.js';
import { StaffPolicy } from './staff.policy.js';
import { StaffService } from './staff.service.js';

@Module({
  // Giới hạn theo IP, chỉ áp cho đăng nhập (xem AuthController). Cả quầy chung một IP
  // nên để rộng; chặn dò mật khẩu từng tài khoản do AuthService lo.
  imports: [AuditModule, ThrottlerModule.forRoot([{ ttl: 60_000, limit: 20 }])],
  controllers: [AuthController, StaffController, AuditController],
  providers: [
    AuthService,
    SessionService,
    StaffPolicy,
    StaffService,
    StaffSessionAuth,
  ],
  exports: [SessionService],
})
export class StaffModule {}
