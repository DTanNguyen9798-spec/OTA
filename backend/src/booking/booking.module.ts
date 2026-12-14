import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module.js';
import {
  BookingController,
  BookingRoomController,
} from './booking.controller.js';
import { BookingService } from './booking.service.js';

@Module({
  imports: [AuditModule],
  controllers: [BookingController, BookingRoomController],
  providers: [BookingService],
  exports: [BookingService],
})
export class BookingModule {}
