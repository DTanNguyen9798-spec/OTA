import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { idSchema } from '../staff/staff.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  createRateRuleSchema,
  type RateRuleInput,
  type RemoveRateRule,
  removeRateRuleSchema,
  type UpdateRateRule,
  updateRateRuleSchema,
} from './rate-rules.js';
import { RateRulesService } from './rate-rules.service.js';

/** Giá riêng theo ngày, thứ, khung giờ của khách sạn người đăng nhập. */
@Controller('hotel/rate-rules')
export class RateRulesController {
  constructor(private readonly rules: RateRulesService) {}

  @Get()
  @Can(StaffPolicy, 'viewRoomRates')
  list(@CurrentUser() user: StaffUser) {
    return this.rules.list(user);
  }

  @Post()
  @Can(StaffPolicy, 'manageRoomRates')
  create(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createRateRuleSchema }) body: RateRuleInput,
  ) {
    return this.rules.create(user, body);
  }

  @Put(':id')
  @Can(StaffPolicy, 'manageRoomRates')
  update(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateRateRuleSchema }) body: UpdateRateRule,
  ) {
    const { expectedUpdatedAt, ...rule } = body;
    return this.rules.update(user, id, rule, expectedUpdatedAt);
  }

  @Delete(':id')
  @HttpCode(204)
  @Can(StaffPolicy, 'manageRoomRates')
  remove(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Query({ schema: removeRateRuleSchema }) query: RemoveRateRule,
  ): Promise<void> {
    return this.rules.remove(user, id, query.expectedUpdatedAt);
  }
}
