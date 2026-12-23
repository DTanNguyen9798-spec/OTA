import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Post,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type PendingDeclarationQuery,
  pendingDeclarationSchema,
} from './stay-declaration.schemas.js';
import { StayDeclarationService } from './stay-declaration.service.js';
import {
  type StayGuestDeclare,
  stayGuestDeclareSchema,
} from './stay-guest.schemas.js';
import { StayGuestService } from './stay-guest.service.js';

/**
 * Trạng thái khai lưu trú (mục 5). Không gửi gì ra ngoài: quầy khai ở nơi khác rồi đánh
 * dấu ở đây. Quyền `declareStayGuests`; khách cũ còn kiểm thêm trong service.
 */
@Controller()
@Can(StaffPolicy, 'declareStayGuests')
export class StayDeclarationController {
  constructor(
    private readonly guests: StayGuestService,
    private readonly declarations: StayDeclarationService,
  ) {}

  /** Ai còn thiếu khai. Không có dữ liệu khách, không ghi nhật ký xem. */
  @Get('stay-declarations/pending')
  pending(
    @CurrentUser() user: StaffUser,
    @Query({ schema: pendingDeclarationSchema }) query: PendingDeclarationQuery,
  ) {
    return this.declarations.pending(user, query);
  }

  /** Đánh dấu đã khai với bản hồ sơ người bấm đang thấy. Gọi lại khi chưa đổi gì thì không ghi thêm. */
  @Post('stay-guests/:id/declaration')
  @HttpCode(200)
  declare(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: stayGuestDeclareSchema }) body: StayGuestDeclare,
  ) {
    return this.guests.declare(user, id, body.expectedUpdatedAt);
  }
}
