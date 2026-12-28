import {
  Body,
  Controller,
  Delete,
  Get,
  Header,
  HttpCode,
  Param,
  Post,
  Put,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type SaleCapInput,
  saleCapSchema,
  type UndoRoomLock,
  undoRoomLockSchema,
} from './room-sales.schemas.js';
import { RoomSalesService } from './room-sales.service.js';

/** Khoá tạm từng phòng: chỉ chặn đơn mới của app Khách. */
@Controller('room-locks')
@Can(StaffPolicy, 'manageRoomSales')
export class RoomLockController {
  constructor(private readonly sales: RoomSalesService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.sales.listLocks(user.hotelId);
  }

  @Put(':roomId')
  lock(
    @CurrentUser() user: StaffUser,
    @Param('roomId', { schema: idSchema }) roomId: string,
  ) {
    return this.sales.lock(user, roomId);
  }

  /** Hoàn tác khoá vừa tạo (có kiểm tra giờ khoá và người khoá). */
  @Post(':roomId/undo')
  @HttpCode(200)
  undo(
    @CurrentUser() user: StaffUser,
    @Param('roomId', { schema: idSchema }) roomId: string,
    @Body({ schema: undoRoomLockSchema }) body: UndoRoomLock,
  ) {
    return this.sales.undoLock(user, roomId, body.lockedAt);
  }

  @Delete(':roomId')
  unlock(
    @CurrentUser() user: StaffUser,
    @Param('roomId', { schema: idSchema }) roomId: string,
  ) {
    return this.sales.unlock(user, roomId);
  }
}

/** Số phòng mở bán cho app Khách theo hạng, trong mốc giờ. */
@Controller('sale-caps')
@Can(StaffPolicy, 'manageRoomSales')
export class SaleCapController {
  constructor(private readonly sales: RoomSalesService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.sales.listCaps(user.hotelId);
  }

  @Post()
  create(
    @CurrentUser() user: StaffUser,
    @Body({ schema: saleCapSchema }) body: SaleCapInput,
  ) {
    return this.sales.setCap(user, body);
  }
}
