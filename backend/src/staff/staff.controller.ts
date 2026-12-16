import {
  Body,
  Controller,
  Delete,
  Get,
  Header,
  HttpCode,
  Param,
  Patch,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { AuditService } from '../audit/audit.service.js';
import { StaffPolicy } from './staff.policy.js';
import {
  type AuditQuery,
  auditQuerySchema,
  type CreateStaff,
  createStaffSchema,
  idSchema,
  permissionSchema,
  type UpdateStaff,
  updateStaffSchema,
} from './staff.schemas.js';
import { StaffService } from './staff.service.js';
import type { StaffPermission, StaffUser } from './staff.types.js';

@Controller('staff')
@Can(StaffPolicy, 'manageStaff')
export class StaffController {
  constructor(private readonly staff: StaffService) {}

  @Get()
  list(@CurrentUser() user: StaffUser) {
    return this.staff.list(user);
  }

  @Post()
  @Header('Cache-Control', 'no-store')
  create(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createStaffSchema }) body: CreateStaff,
  ) {
    return this.staff.create(user, body);
  }

  @Patch(':id')
  update(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateStaffSchema }) body: UpdateStaff,
  ) {
    return this.staff.update(user, id, body);
  }

  /** Chủ cấp quyền duyệt. Cấp lại quyền đã có thì không đổi gì. */
  @Put(':id/permissions/:permission')
  @Can(StaffPolicy, 'grantApprovals')
  grantPermission(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Param('permission', { schema: permissionSchema })
    permission: StaffPermission,
  ) {
    return this.staff.setPermission(user, id, permission, true);
  }

  /** Chủ thu quyền duyệt, có hiệu lực từ request kế tiếp của người đó. */
  @Delete(':id/permissions/:permission')
  @Can(StaffPolicy, 'grantApprovals')
  revokePermission(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Param('permission', { schema: permissionSchema })
    permission: StaffPermission,
  ) {
    return this.staff.setPermission(user, id, permission, false);
  }

  @Post(':id/reset-password')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  resetPassword(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.staff.resetPassword(user, id);
  }

  @Post(':id/revoke-sessions')
  @HttpCode(200)
  revokeSessions(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.staff.revokeSessions(user, id);
  }
}

@Controller('audit-log')
export class AuditController {
  constructor(private readonly audit: AuditService) {}

  @Get()
  @Can(StaffPolicy, 'viewAuditLog')
  list(
    @CurrentUser() user: StaffUser,
    @Query({ schema: auditQuerySchema }) query: AuditQuery,
  ) {
    return this.audit.list(user.hotelId, query.limit, query.before);
  }
}
