import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Put,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type AssignArea,
  assignAreaSchema,
  type CreateArea,
  createAreaSchema,
  type UpdateArea,
  updateAreaSchema,
} from './area.schemas.js';
import { AreaService } from './area.service.js';

/** Danh sách khu vực chung, để chủ chọn khu vực cho khách sạn mình. Chỉ xem. */
@Controller('areas')
@Can(StaffPolicy, 'assignHotelArea')
export class AreaController {
  constructor(private readonly areas: AreaService) {}

  @Get()
  list() {
    return this.areas.list();
  }
}

/**
 * Tạo, đổi tên, đổi thứ tự, xoá khu vực: chỉ quản trị toàn hệ thống (phương án B, chốt
 * 15/12/2026). Token nhân viên khách sạn, kể cả chủ, không dùng được ở đây (401).
 */
@Controller('platform/areas')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageAreas')
export class PlatformAreaController {
  constructor(private readonly areas: AreaService) {}

  @Get()
  list() {
    return this.areas.list();
  }

  @Post()
  create(
    @CurrentUser() admin: PlatformAdmin,
    @Body({ schema: createAreaSchema }) body: CreateArea,
  ) {
    return this.areas.create(admin, body);
  }

  @Patch(':id')
  update(
    @CurrentUser() admin: PlatformAdmin,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateAreaSchema }) body: UpdateArea,
  ) {
    return this.areas.update(admin, id, body);
  }

  /** Chỉ xoá được khu vực chưa gắn khách sạn nào (409 `area_in_use`). */
  @Delete(':id')
  remove(
    @CurrentUser() admin: PlatformAdmin,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.areas.remove(admin, id);
  }
}

/** Khu vực của khách sạn người đăng nhập (`hotels.area_id`). */
@Controller('hotel/area')
@Can(StaffPolicy, 'assignHotelArea')
export class HotelAreaController {
  constructor(private readonly areas: AreaService) {}

  @Get()
  get(@CurrentUser() user: StaffUser) {
    return this.areas.hotelArea(user);
  }

  @Put()
  assign(
    @CurrentUser() user: StaffUser,
    @Body({ schema: assignAreaSchema }) body: AssignArea,
  ) {
    return this.areas.setHotelArea(user, body.areaId);
  }

  @Delete()
  unassign(@CurrentUser() user: StaffUser) {
    return this.areas.setHotelArea(user, null);
  }
}
