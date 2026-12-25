import { Module, StandardSchemaValidationPipe } from '@nestjs/common';
import { APP_PIPE } from '@nestjs/core';
import { AuthenticationModule } from '@nestjs/authentication';
import { AuthorizationModule } from '@nestjs/authorization';
import { createObserveModule } from '@nestjs/observe';
import { z } from 'zod';
import { AlertModule } from './alert/alert.module.js';
import { AreaModule } from './area/area.module.js';
import { AppController } from './app.controller.js';
import { BookingModule } from './booking/booking.module.js';
import { CashShiftModule } from './cash-shift/cash-shift.module.js';
import { ChannelModule } from './channel/channel.module.js';
import { GuestModule } from './booking/guest.module.js';
import { DatabaseModule } from './database/database.module.js';
import { HotelModule } from './hotel/hotel.module.js';
import { IntakeModule } from './intake/intake.module.js';
import { PaymentModule } from './payment/payment.module.js';
import { OutboxModule } from './outbox/outbox.module.js';
import { PlatformModule } from './platform/platform.module.js';
import { PrivacyModule } from './privacy/privacy.module.js';
import { DeviceTokenModule } from './push/device-token.module.js';
import { ReportModule } from './report/report.module.js';
import { SettlementModule } from './settlement/settlement.module.js';
import { StaffModule } from './staff/staff.module.js';
import { StayModule } from './stay/stay.module.js';

// App hiện thẳng câu báo kiểm tra dữ liệu: chỗ nào schema chưa tự đặt câu thì dùng tiếng Việt.
z.config(z.locales.vi());

export const { ObserveModule, ObserveInstrument } = createObserveModule();

@Module({
  imports: [
    // Distributed tracing, auto-correlated logs, request/job metrics, error
    // telemetry, alarms, and more — out of the box. Sign up at https://observe.nestjs.com,
    // then run `npx @nestjs/observe link` to write your key pair into .env.
    ObserveModule.forRoot({
      appKey: process.env.OBSERVE_APP_KEY ?? 'YOUR_APP_KEY',
      appSecret: process.env.OBSERVE_APP_SECRET ?? 'YOUR_APP_SECRET',
      serviceId: 'backend',
    }),
    // Hai guard toàn cục, đúng thứ tự này: chưa đăng nhập thì 401, rồi route nào không
    // khai quyền bằng @Can(...) thì 403. Mở cho người ngoài phải ghi rõ @Public().
    AuthenticationModule.forRoot({}),
    AuthorizationModule.forRoot(),
    DatabaseModule,
    StaffModule,
    PlatformModule,
    BookingModule,
    GuestModule,
    HotelModule,
    OutboxModule,
    PaymentModule,
    CashShiftModule,
    AlertModule,
    AreaModule,
    ChannelModule,
    IntakeModule,
    PrivacyModule,
    DeviceTokenModule,
    ReportModule,
    SettlementModule,
    StayModule,
  ],
  controllers: [AppController],
  providers: [
    { provide: APP_PIPE, useFactory: () => new StandardSchemaValidationPipe() },
  ],
})
export class AppModule {}
