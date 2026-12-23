import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Put,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { idSchema } from '../staff/staff.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type DeleteRoomRate,
  deleteRoomRateSchema,
  type PutRoomRate,
  putRoomRateSchema,
} from './room-rates.js';
import { RoomRatesService } from './room-rates.service.js';

/** Bảng giá thường theo hạng phòng của khách sạn người đăng nhập. */
@Controller('hotel/room-rates')
export class RoomRatesController {
  constructor(private readonly rates: RoomRatesService) {}

  @Get()
  @Can(StaffPolicy, 'viewRoomRates')
  list(@CurrentUser() user: StaffUser) {
    return this.rates.list(user);
  }

  @Put(':roomTypeId')
  @Can(StaffPolicy, 'manageRoomRates')
  put(
    @CurrentUser() user: StaffUser,
    @Param('roomTypeId', { schema: idSchema }) roomTypeId: string,
    @Body({ schema: putRoomRateSchema }) body: PutRoomRate,
  ) {
    return this.rates.put(user, roomTypeId, body);
  }

  /** Đưa hạng về "chưa có giá". Cùng quyền với sửa giá (chủ, quản lý). */
  @Delete(':roomTypeId')
  @Can(StaffPolicy, 'manageRoomRates')
  remove(
    @CurrentUser() user: StaffUser,
    @Param('roomTypeId', { schema: idSchema }) roomTypeId: string,
    @Query({ schema: deleteRoomRateSchema }) query: DeleteRoomRate,
  ) {
    return this.rates.remove(user, roomTypeId, query.expected);
  }
}
