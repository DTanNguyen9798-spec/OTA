import { Body, Controller, Get, Patch } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type UpdateAlertSettings,
  updateAlertSettingsSchema,
} from './alert-settings.js';
import { AlertSettingsService } from './alert-settings.service.js';

/** Bật báo lại bằng tin nhắn và hạn mức tin mỗi ngày của khách sạn người đăng nhập. */
@Controller('hotel/alert-settings')
export class AlertSettingsController {
  constructor(private readonly settings: AlertSettingsService) {}

  /** Lễ tân cũng xem được, để biết tin nhắn dự phòng đang tắt vì hết hạn mức. */
  @Get()
  @Can(StaffPolicy, 'viewAlertSettings')
  get(@CurrentUser() user: StaffUser) {
    return this.settings.get(user);
  }

  @Patch()
  @Can(StaffPolicy, 'manageAlertSettings')
  update(
    @CurrentUser() user: StaffUser,
    @Body({ schema: updateAlertSettingsSchema }) body: UpdateAlertSettings,
  ) {
    return this.settings.update(user, body);
  }
}
