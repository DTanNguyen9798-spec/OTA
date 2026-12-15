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

/** Danh sách khu vực chung cho app Khách. Chưa có vai trò quản trị hệ thống: tạm cho chủ. */
@Controller('areas')
@Can(StaffPolicy, 'manageAreas')
export class AreaController {
  constructor(private readonly areas: AreaService) {}

  @Get()
  list() {
    return this.areas.list();
  }

  @Post()
  create(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createAreaSchema }) body: CreateArea,
  ) {
    return this.areas.create(user, body);
  }

  @Patch(':id')
  update(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateAreaSchema }) body: UpdateArea,
  ) {
    return this.areas.update(user, id, body);
  }
}

/** Khu vực của khách sạn người đăng nhập (`hotels.area_id`). */
@Controller('hotel/area')
@Can(StaffPolicy, 'manageAreas')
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
