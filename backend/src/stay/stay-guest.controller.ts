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
  type StayGuestInput,
  stayGuestProfileSchema,
  type StayGuestUpdate,
  stayGuestUpdateSchema,
} from './stay-guest.schemas.js';
import { StayGuestService } from './stay-guest.service.js';

/**
 * Hồ sơ khai lưu trú (mục 5, quyền mục 11). Dữ liệu khách chỉ đi trong body, không trên URL.
 * Route chặn người không xem được giấy tờ khách đang ở; khách cũ còn kiểm thêm trong service.
 */
@Controller()
@Can(StaffPolicy, 'viewCurrentGuestDocuments')
export class StayGuestController {
  constructor(private readonly guests: StayGuestService) {}

  /** Danh sách không có dữ liệu khách, không ghi nhật ký xem. */
  @Get('booking-rooms/:id/guests')
  list(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.guests.list(user, id);
  }

  @Post('booking-rooms/:id/guests')
  create(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: stayGuestProfileSchema }) body: StayGuestInput,
  ) {
    return this.guests.create(user, id, body);
  }

  /** Xem đầy đủ một hồ sơ: mỗi lần gọi ghi `stay_guest.viewed`. */
  @Get('stay-guests/:id')
  @Header('Cache-Control', 'no-store')
  view(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.guests.view(user, id);
  }

  @Put('stay-guests/:id')
  replace(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: stayGuestUpdateSchema }) body: StayGuestUpdate,
  ) {
    const { expectedUpdatedAt, ...profile } = body;
    return this.guests.replace(user, id, profile, expectedUpdatedAt);
  }

  /** Chủ xoá hồ sơ nhập nhầm: ghi `stay_guest.deleted`, trả 204. */
  @Delete('stay-guests/:id')
  @Can(StaffPolicy, 'deleteStayGuests')
  @HttpCode(204)
  async remove(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ): Promise<void> {
    await this.guests.remove(user, id);
  }
}
