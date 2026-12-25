import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import {
  BookingController,
  BookingRoomController,
  RoomController,
} from './booking.controller.js';
import { BookingAckService } from './booking-ack.service.js';
import { BookingListService } from './booking-list.service.js';
import { BookingService } from './booking.service.js';
import { FrontDeskService } from './front-desk.service.js';
import {
  RoomLockController,
  SaleCapController,
} from './room-sales.controller.js';
import { RoomCleaningService } from './room-cleaning.service.js';
import { RoomSalesService } from './room-sales.service.js';

@Module({
  imports: [AuditModule],
  controllers: [
    BookingController,
    BookingRoomController,
    RoomController,
    RoomLockController,
    SaleCapController,
  ],
  providers: [
    BookingService,
    BookingAckService,
    FrontDeskService,
    BookingListService,
    RoomSalesService,
    RoomCleaningService,
  ],
  exports: [BookingService, RoomCleaningService],
})
export class BookingModule {}
