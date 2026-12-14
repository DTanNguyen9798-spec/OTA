import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Post,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CreateAlertContact,
  createAlertContactSchema,
} from './alert-contact.schemas.js';
import { AlertContactService } from './alert-contact.service.js';

/** Số nhận tin nhắn dự phòng khi đơn chưa ai nhận. Không API nào trả số đầy đủ. */
@Controller('alert-contacts')
@Can(StaffPolicy, 'manageAlertContacts')
export class AlertContactController {
  constructor(private readonly contacts: AlertContactService) {}

  @Get()
  list(@CurrentUser() user: StaffUser) {
    return this.contacts.list(user);
  }

  @Post()
  create(
    @CurrentUser() user: StaffUser,
    @Body({ schema: createAlertContactSchema }) body: CreateAlertContact,
  ) {
    return this.contacts.create(user, body);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.contacts.remove(user, id);
  }
}
