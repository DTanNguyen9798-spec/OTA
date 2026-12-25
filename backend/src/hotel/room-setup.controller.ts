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
  type UpdateRoom,
  updateRoomSchema,
  type UpdateRoomType,
  updateRoomTypeSchema,
} from './room-setup.js';
import { RoomSetupService } from './room-setup.service.js';

/**
 * Thêm hạng phòng và phòng, sửa tên, mô tả, tiện ích của hạng; ngừng, bật lại, sửa mã, đổi hạng của phòng, cho
 * khách sạn người đăng nhập (chủ, quản lý).
 */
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

  @Patch('rooms/:roomId')
  @Can(StaffPolicy, 'manageRooms')
  updateRoom(
    @CurrentUser() user: StaffUser,
    @Param('roomId', { schema: idSchema }) roomId: string,
    @Body({ schema: updateRoomSchema }) body: UpdateRoom,
  ) {
    return this.setup.updateRoom(user, roomId, body);
  }
}
