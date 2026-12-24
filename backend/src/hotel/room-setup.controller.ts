import { Body, Controller, Post } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CreateRoom,
  createRoomSchema,
  type CreateRoomType,
  createRoomTypeSchema,
} from './room-setup.js';
import { RoomSetupService } from './room-setup.service.js';

/** Thêm hạng phòng và phòng của khách sạn người đăng nhập (chủ, quản lý). */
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

  @Post('rooms')
  @Can(StaffPolicy, 'manageRooms')
  createRoom(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createRoomSchema }) body: CreateRoom,
  ) {
    return this.setup.createRoom(user, body);
  }
}
