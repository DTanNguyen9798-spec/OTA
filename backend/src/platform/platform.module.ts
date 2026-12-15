import { Module } from '@nestjs/common';
import { PlatformAdminAuth } from './platform-admin.auth.js';
import { PlatformAdminService } from './platform-admin.service.js';
import { PlatformAuditService } from './platform-audit.service.js';
import { PlatformSessionService } from './platform-session.service.js';
import { PlatformPolicy } from './platform.policy.js';

/**
 * Quản trị toàn hệ thống, tách khỏi tài khoản khách sạn (`staff`): bảng, phiên, nhật ký
 * và policy riêng. Cấp quyền chỉ bằng lệnh trên máy chủ.
 */
@Module({
  providers: [
    PlatformAdminAuth,
    PlatformAdminService,
    PlatformAuditService,
    PlatformPolicy,
    PlatformSessionService,
  ],
  exports: [PlatformAuditService],
})
export class PlatformModule {}
