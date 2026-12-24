import { Body, Controller, Param, Post } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CreateRoom,
  createRoomSchema,
  type CreateRoomType,
  createRoomTypeSchema,
} from './rooms.js';
import { RoomsService } from './rooms.service.js';

/** Thêm hạng phòng và phòng cho khách sạn người đăng nhập. */
@Controller('hotel/room-types')
export class RoomsController {
  constructor(private readonly rooms: RoomsService) {}

  @Post()
  @Can(StaffPolicy, 'manageRooms')
  createType(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createRoomTypeSchema }) body: CreateRoomType,
  ) {
    return this.rooms.createType(user, body);
  }

  @Post(':roomTypeId/rooms')
  @Can(StaffPolicy, 'manageRooms')
  createRoom(
    @CurrentUser() user: StaffUser,
    @Param('roomTypeId', { schema: idSchema }) roomTypeId: string,
    @Body({ schema: createRoomSchema }) body: CreateRoom,
  ) {
    return this.rooms.createRoom(user, roomTypeId, body);
  }
}
