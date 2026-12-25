import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import { CashShiftController } from './cash-shift.controller.js';
import { CashShiftService } from './cash-shift.service.js';

/** Kết ca tiền mặt: két mỗi ca, khoản chi lấy từ két, phiếu thừa/thiếu. */
@Module({
  imports: [AuditModule],
  controllers: [CashShiftController],
  providers: [CashShiftService],
})
export class CashShiftModule {}
