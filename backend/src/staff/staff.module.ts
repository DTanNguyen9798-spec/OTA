import { Module } from '@nestjs/common';
import { ThrottlerModule } from '@nestjs/throttler';
import { AuditModule } from '../audit/audit.module.js';
import { AuthController } from './auth.controller.js';
import { AuthService } from './auth.service.js';
import { THROTTLER_OPTIONS } from './throttler.options.js';
import { SessionService } from './session.service.js';
import { StaffSessionAuth } from './staff-session.auth.js';
import { AuditController, StaffController } from './staff.controller.js';
import { StaffPolicy } from './staff.policy.js';
import { StaffService } from './staff.service.js';

@Module({
  imports: [AuditModule, ThrottlerModule.forRoot(THROTTLER_OPTIONS)],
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
