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
import { idSchema } from '../staff/staff.schemas.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type CloseShift,
  closeShiftSchema,
  type RecordExpense,
  recordExpenseSchema,
  type ShiftPaymentsQuery,
  shiftPaymentsQuerySchema,
  type ShiftsQuery,
  shiftsQuerySchema,
} from './cash-shift.js';
import { CashShiftService } from './cash-shift.service.js';

/** Kết ca tiền mặt của khách sạn người đăng nhập (câu 102: A). */
@Controller('cash-shifts')
export class CashShiftController {
  constructor(private readonly shifts: CashShiftService) {}

  @Get('current')
  @Can(StaffPolicy, 'closeCashShifts')
  current(@CurrentUser() user: StaffUser) {
    return this.shifts.current(user);
  }

  @Post('current/expenses')
  @Can(StaffPolicy, 'closeCashShifts')
  recordExpense(
    @CurrentUser() user: StaffUser,
    @Body({ schema: recordExpenseSchema }) body: RecordExpense,
  ) {
    return this.shifts.recordExpense(user, body);
  }

  @Post('expenses/:id/void')
  @HttpCode(200)
  @Can(StaffPolicy, 'closeCashShifts')
  voidExpense(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.shifts.voidExpense(user, id);
  }

  @Post('current/close')
  @Can(StaffPolicy, 'closeCashShifts')
  close(
    @CurrentUser() user: StaffUser,
    @Body({ schema: closeShiftSchema }) body: CloseShift,
  ) {
    return this.shifts.close(user, body);
  }

  @Get()
  @Can(StaffPolicy, 'viewCashShifts')
  list(
    @CurrentUser() user: StaffUser,
    @Query({ schema: shiftsQuerySchema }) query: ShiftsQuery,
  ) {
    return this.shifts.list(user, query);
  }

  @Get(':id')
  @Can(StaffPolicy, 'viewCashShifts')
  detail(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.shifts.detail(user, id);
  }

  @Get(':id/payments')
  @Can(StaffPolicy, 'viewCashShifts')
  payments(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Query({ schema: shiftPaymentsQuerySchema }) query: ShiftPaymentsQuery,
  ) {
    return this.shifts.payments(user, id, query);
  }
}
