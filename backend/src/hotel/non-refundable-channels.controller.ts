import { Body, Controller, Get, Header, Param, Put } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { channelCodeParamSchema } from '../channel/channel.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type UpdateNonRefundableChannel,
  updateNonRefundableChannelSchema,
} from './non-refundable-channels.js';
import { NonRefundableChannelsService } from './non-refundable-channels.service.js';

/**
 * Chủ chọn kênh nào được đánh dấu đơn không hoàn tiền. Quầy biết kênh nào được qua
 * `nonRefundableAllowed` của `GET /channels`.
 */
@Controller('hotel/non-refundable-channels')
@Can(StaffPolicy, 'manageNonRefundableChannels')
export class NonRefundableChannelsController {
  constructor(private readonly channels: NonRefundableChannelsService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.channels.list(user);
  }

  @Put(':code')
  update(
    @CurrentUser() user: StaffUser,
    @Param('code', { schema: channelCodeParamSchema }) code: string,
    @Body({ schema: updateNonRefundableChannelSchema })
    body: UpdateNonRefundableChannel,
  ) {
    return this.channels.update(user, code, body);
  }
}
