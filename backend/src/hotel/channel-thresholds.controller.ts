import { Body, Controller, Get, Header, Param, Put } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { channelCodeParamSchema } from '../channel/channel.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type UpdateChannelThreshold,
  updateChannelThresholdSchema,
} from './channel-thresholds.js';
import { ChannelThresholdsService } from './channel-thresholds.service.js';

/** Ngưỡng đóng kênh: mỗi kênh một số, hạng còn từ số đó trở xuống thì nhắc lễ tân. */
@Controller('hotel/channel-thresholds')
export class ChannelThresholdsController {
  constructor(private readonly thresholds: ChannelThresholdsService) {}

  @Get()
  @Can(StaffPolicy, 'viewChannelThresholds')
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.thresholds.list(user);
  }

  @Put(':channelCode')
  @Can(StaffPolicy, 'manageChannelThresholds')
  update(
    @CurrentUser() user: StaffUser,
    @Param('channelCode', { schema: channelCodeParamSchema })
    channelCode: string,
    @Body({ schema: updateChannelThresholdSchema })
    body: UpdateChannelThreshold,
  ) {
    return this.thresholds.update(user, channelCode, body);
  }
}

/** Hạng phòng cần nhắc đóng kênh trong 24 giờ tới. Chỉ đọc. */
@Controller('hotel/channel-close-alerts')
@Can(StaffPolicy, 'operateBookings')
export class ChannelCloseAlertsController {
  constructor(private readonly thresholds: ChannelThresholdsService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.thresholds.closeAlerts(user);
  }
}
