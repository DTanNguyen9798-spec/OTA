import { Body, Controller, Get, Patch } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { type UpdateCleaning, updateCleaningSchema } from './cleaning.js';
import { CleaningService } from './cleaning.service.js';

/** Phút dọn phòng giữa hai khách của khách sạn người đăng nhập. */
@Controller('hotel/cleaning')
export class CleaningController {
  constructor(private readonly cleaning: CleaningService) {}

  @Get()
  @Can(StaffPolicy, 'viewCleaning')
  get(@CurrentUser() user: StaffUser) {
    return this.cleaning.get(user);
  }

  @Patch()
  @Can(StaffPolicy, 'manageCleaning')
  update(
    @CurrentUser() user: StaffUser,
    @Body({ schema: updateCleaningSchema }) body: UpdateCleaning,
  ) {
    return this.cleaning.update(user, body);
  }
}
