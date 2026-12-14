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

@Module({
  imports: [AuditModule],
  controllers: [BookingController, BookingRoomController, RoomController],
  providers: [
    BookingService,
    BookingAckService,
    FrontDeskService,
    BookingListService,
  ],
  exports: [BookingService],
})
export class BookingModule {}
