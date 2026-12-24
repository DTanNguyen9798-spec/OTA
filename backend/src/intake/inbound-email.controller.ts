import {
  Controller,
  Get,
  Header,
  HttpCode,
  Param,
  Post,
  Query,
  Res,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import type { Response } from 'express';
import { PlatformAdminRoute } from '../platform/platform-admin.auth.js';
import { PlatformPolicy } from '../platform/platform.policy.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type InboundEmailQuery,
  inboundEmailQuerySchema,
  type InboundEmailView,
} from './inbound-email.js';
import { InboundEmailService } from './inbound-email.service.js';
import { MailboxStatusService } from './mailbox-status.service.js';

/** Danh sách bị cắt thì báo bằng header `X-Truncated`, như `/payment-reviews`. */
function send(
  response: Response,
  { items, truncated }: { items: InboundEmailView[]; truncated: boolean },
) {
  if (truncated) response.setHeader('X-Truncated', 'true');
  return items;
}

/** Thư của kênh cần xem tay, chỉ của khách sạn người đăng nhập. */
@Controller('inbound-emails')
@Can(StaffPolicy, 'approveChannelBookings')
export class InboundEmailController {
  constructor(private readonly emails: InboundEmailService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  async list(
    @CurrentUser() user: StaffUser,
    @Query({ schema: inboundEmailQuerySchema }) query: InboundEmailQuery,
    @Res({ passthrough: true }) response: Response,
  ) {
    return send(response, await this.emails.list(user.hotelId, query.status));
  }

  /** Thư gốc: chỉ Chủ, mỗi lần xem ghi nhật ký. */
  @Get(':id/raw')
  @Header('Cache-Control', 'no-store')
  @Can(StaffPolicy, 'viewRawEmails')
  raw(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.emails.viewRaw(user, id);
  }

  @Post(':id/handled')
  @HttpCode(200)
  handled(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.emails.handleForHotel(user, id);
  }
}

/** Thư không nhận ra khách sạn: chỉ quản trị toàn hệ thống. */
@Controller('platform/inbound-emails')
@PlatformAdminRoute()
@Can(PlatformPolicy, 'manageUnmatchedEmails')
export class PlatformInboundEmailController {
  constructor(
    private readonly emails: InboundEmailService,
    private readonly mailbox: MailboxStatusService,
  ) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  async list(
    @Query({ schema: inboundEmailQuerySchema }) query: InboundEmailQuery,
    @Res({ passthrough: true }) response: Response,
  ) {
    return send(response, await this.emails.list(null, query.status));
  }

  /** Máy chủ có đang đọc được hộp thư không. */
  @Get('mailbox')
  @Header('Cache-Control', 'no-store')
  mailboxStatus() {
    return this.mailbox.status();
  }

  @Post(':id/handled')
  @HttpCode(200)
  handled(
    @CurrentUser() admin: PlatformAdmin,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.emails.handleUnmatched(admin, id);
  }
}
