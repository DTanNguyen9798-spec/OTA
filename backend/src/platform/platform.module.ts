import { Module } from '@nestjs/common';
import { HotelProvisionService } from './hotel-provision.service.js';
import {
  PlatformAuthController,
  PlatformAuthService,
} from './platform-auth.controller.js';
import { PlatformAdminAuth } from './platform-admin.auth.js';
import { PlatformAdminService } from './platform-admin.service.js';
import {
  PlatformAuditLogController,
  PlatformAuditLogService,
} from './platform-audit-log.controller.js';
import { PlatformAuditService } from './platform-audit.service.js';
import { PlatformSessionService } from './platform-session.service.js';
import { PlatformPolicy } from './platform.policy.js';

/**
 * Quản trị toàn hệ thống, tách khỏi tài khoản khách sạn (`staff`): bảng, phiên, nhật ký
 * và policy riêng. Cấp quyền chỉ bằng lệnh trên máy chủ.
 */
@Module({
  controllers: [PlatformAuthController, PlatformAuditLogController],
  providers: [
    HotelProvisionService,
    PlatformAdminAuth,
    PlatformAdminService,
    PlatformAuditLogService,
    PlatformAuditService,
    PlatformAuthService,
    PlatformPolicy,
    PlatformSessionService,
  ],
  exports: [PlatformAuditService],
})
export class PlatformModule {}
