import { Body, Controller, Param, Patch, Post } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { idSchema } from '../staff/staff.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CreateRoom,
  createRoomSchema,
  type CreateRoomType,
  createRoomTypeSchema,
  type UpdateRoomType,
  updateRoomTypeSchema,
} from './room-setup.js';
import { RoomSetupService } from './room-setup.service.js';

/** Thêm hạng phòng và phòng, sửa tên hạng của khách sạn người đăng nhập (chủ, quản lý). */
@Controller('hotel')
export class RoomSetupController {
  constructor(private readonly setup: RoomSetupService) {}

  @Post('room-types')
  @Can(StaffPolicy, 'manageRooms')
  createRoomType(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createRoomTypeSchema }) body: CreateRoomType,
  ) {
    return this.setup.createRoomType(user, body);
  }

  @Patch('room-types/:id')
  @Can(StaffPolicy, 'manageRooms')
  updateRoomType(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateRoomTypeSchema }) body: UpdateRoomType,
  ) {
    return this.setup.updateRoomType(user, id, body);
  }

  @Post('rooms')
  @Can(StaffPolicy, 'manageRooms')
  createRoom(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createRoomSchema }) body: CreateRoom,
  ) {
    return this.setup.createRoom(user, body);
  }
}
