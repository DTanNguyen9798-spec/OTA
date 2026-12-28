import {
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  Param,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { StaffPolicy } from '../staff/staff.policy.js';
import { idSchema } from '../staff/staff.schemas.js';
import type { StaffUser } from '../staff/staff.types.js';
import { BookingAckService } from './booking-ack.service.js';
import { BookingListService } from './booking-list.service.js';
import {
  type AmendStay,
  amendStaySchema,
  type AssignRoom,
  assignRoomSchema,
  type AvailabilityQuery,
  availabilityQuerySchema,
  inventoryQuerySchema,
  type InventoryQuery,
  type BookingList,
  bookingListSchema,
  type CheckIn,
  checkInSchema,
  type CompleteStay,
  completeStaySchema,
  type Confirm,
  confirmSchema,
  type Extend,
  extendSchema,
  type ExternalCode,
  externalCodeSchema,
  type Hold,
  holdSchema,
  type MoveGuest,
  moveGuestSchema,
  type NonRefundable,
  nonRefundableSchema,
  type RoomCleaned,
  roomCleanedSchema,
  type WalkIn,
  walkInSchema,
  type Cancel,
  cancelSchema,
  type UpdateCancelledBy,
  updateCancelledBySchema,
} from './booking.schemas.js';
import { type BookingActor, BookingService } from './booking.service.js';
import { FrontDeskService } from './front-desk.service.js';
import { RoomCleaningService } from './room-cleaning.service.js';

const actorOf = (user: StaffUser): BookingActor => ({
  hotelId: user.hotelId,
  staffId: user.id,
});

@Controller('bookings')
@Can(StaffPolicy, 'operateBookings')
export class BookingController {
  constructor(
    private readonly bookings: BookingService,
    private readonly acks: BookingAckService,
    private readonly frontDesk: FrontDeskService,
    private readonly lists: BookingListService,
  ) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(
    @CurrentUser() user: StaffUser,
    @Query({ schema: bookingListSchema }) query: BookingList,
  ) {
    return this.lists.bookings(user.hotelId, query);
  }

  @Get('availability')
  availability(
    @CurrentUser() user: StaffUser,
    @Query({ schema: availabilityQuerySchema }) query: AvailabilityQuery,
  ) {
    return this.bookings.findAvailability(
      user.hotelId,
      query.startsAt,
      query.endsAt,
    );
  }

  @Get('inventory')
  @Header('Cache-Control', 'no-store')
  inventory(
    @CurrentUser() user: StaffUser,
    @Query({ schema: inventoryQuerySchema }) query: InventoryQuery,
  ) {
    return this.bookings.findInventory(
      user.hotelId,
      query.startsAt,
      query.endsAt,
    );
  }

  // Phải đứng sau 'availability', nếu không ":id" sẽ nuốt mất route đó.
  @Get(':id')
  @Header('Cache-Control', 'no-store')
  get(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.lists.booking(user.hotelId, id);
  }

  /** Khách vào thẳng quầy: tạo booking và nhận phòng trong một bước. */
  @Post('walk-in')
  walkIn(
    @CurrentUser() user: StaffUser,
    @Body({ schema: walkInSchema }) body: WalkIn,
  ) {
    return this.frontDesk.walkIn(actorOf(user), body);
  }

  @Post()
  hold(
    @CurrentUser() user: StaffUser,
    @Body({ schema: holdSchema }) body: Hold,
  ) {
    return this.bookings.hold(actorOf(user), body);
  }

  @Post(':id/confirm')
  @HttpCode(200)
  confirm(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: confirmSchema }) body: Confirm,
  ) {
    return this.bookings.confirm(actorOf(user), id, body.externalCode);
  }

  /** Bổ sung mã đơn của kênh khi lúc xác nhận quên nhập. Không sửa mã đã có. */
  @Put(':id/external-code')
  addExternalCode(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: externalCodeSchema }) body: ExternalCode,
  ) {
    return this.bookings.addExternalCode(actorOf(user), id, body.externalCode);
  }

  /** Đánh dấu đơn không hoàn tiền: huỷ hay không đến vẫn tính công nợ (mục 12). */
  @Put(':id/non-refundable')
  @Can(StaffPolicy, 'markNonRefundable')
  setNonRefundable(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: nonRefundableSchema }) body: NonRefundable,
  ) {
    return this.bookings.setNonRefundable(
      actorOf(user),
      id,
      body.nonRefundable,
      body.confirmEndedPeriod,
    );
  }

  /** "Nhận đơn": báo cho cả quầy là đã có người thấy đơn. Không có body. */
  @Post(':id/acknowledge')
  @HttpCode(200)
  acknowledge(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.acks.acknowledge(actorOf(user), id);
  }

  @Post(':id/cancel')
  @HttpCode(200)
  cancel(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: cancelSchema }) body: Cancel,
  ) {
    return this.bookings.cancel(
      actorOf(user),
      id,
      body.cancelledBy,
      body.confirmEndedPeriod,
    );
  }

  /** Sửa bên huỷ khi quầy chọn nhầm, hoặc bổ sung cho đơn huỷ trước đây. */
  @Put(':id/cancelled-by')
  @Can(StaffPolicy, 'markNonRefundable')
  setCancelledBy(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: updateCancelledBySchema }) body: UpdateCancelledBy,
  ) {
    return this.bookings.setCancelledBy(
      actorOf(user),
      id,
      body.cancelledBy,
      body.confirmEndedPeriod,
    );
  }

  /** Bỏ giữ chỗ: chỉ huỷ đơn còn đang giữ, đơn đã xác nhận thì không đổi gì. */
  @Post(':id/release-hold')
  @HttpCode(200)
  releaseHold(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.bookings.releaseHold(actorOf(user), id);
  }
}

/** `id` là lượt ở (booking_rooms), không phải booking: một booking có thể có nhiều phòng. */
@Controller('booking-rooms')
@Can(StaffPolicy, 'operateBookings')
export class BookingRoomController {
  constructor(
    private readonly bookings: BookingService,
    private readonly frontDesk: FrontDeskService,
  ) {}

  @Post(':id/move')
  @HttpCode(200)
  move(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: moveGuestSchema }) body: MoveGuest,
  ) {
    return this.bookings.moveGuest(actorOf(user), id, body.roomId);
  }

  /**
   * Phòng mà khách cùng tên đang hoặc sắp ở, cho lượt chưa xếp phòng (mục 8).
   * Chỉ là gợi ý, lễ tân quyết định. Không trả tên khách.
   */
  @Get(':id/room-suggestions')
  @Header('Cache-Control', 'no-store')
  suggestRooms(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.bookings.suggestRooms(user.hotelId, id);
  }

  @Post(':id/assign')
  @HttpCode(200)
  assignRoom(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: assignRoomSchema }) body: AssignRoom,
  ) {
    return this.frontDesk.assignRoom(actorOf(user), id, body.roomId);
  }

  @Post(':id/check-in')
  @HttpCode(200)
  checkIn(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: checkInSchema }) body: CheckIn,
  ) {
    return this.frontDesk.checkIn(actorOf(user), id, body.roomId);
  }

  @Post(':id/check-out')
  @HttpCode(200)
  checkOut(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.frontDesk.checkOut(actorOf(user), id);
  }

  @Post(':id/extend')
  @HttpCode(200)
  extend(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: extendSchema }) body: Extend,
  ) {
    return this.frontDesk.extend(actorOf(user), id, body.endsAt);
  }

  /** Sửa lượt đã chốt, bắt buộc lý do, có nhật ký (mục 11). */
  @Post(':id/amend')
  @HttpCode(200)
  @Can(StaffPolicy, 'editClosedBookings')
  amend(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: amendStaySchema }) body: AmendStay,
  ) {
    return this.frontDesk.amendClosedStay(actorOf(user), id, body);
  }

  /**
   * "Khách đã ở xong": lượt quá giờ ra mà quầy quên nhận phòng (câu 98: A). Chủ, Quản lý;
   * service đọc lại quyền trong transaction. Bắt buộc phòng và lý do, có nhật ký.
   */
  @Post(':id/stayed')
  @HttpCode(200)
  @Can(StaffPolicy, 'completeMissedStays')
  completeMissedStay(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: completeStaySchema }) body: CompleteStay,
  ) {
    return this.frontDesk.completeMissedStay(user, id, body);
  }

  @Post(':id/no-show')
  @HttpCode(200)
  markNoShow(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
  ) {
    return this.frontDesk.markNoShow(actorOf(user), id);
  }
}

@Controller('rooms')
@Can(StaffPolicy, 'operateBookings')
export class RoomController {
  constructor(
    private readonly lists: BookingListService,
    private readonly cleaning: RoomCleaningService,
  ) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  list(@CurrentUser() user: StaffUser) {
    return this.lists.rooms(user.hotelId);
  }

  /**
   * "Đã dọn xong" (câu 101: A): bỏ nhắc "Chưa dọn" của lượt trả `bookingRoomId`. Chỉ để nhắc,
   * không đổi tồn phòng. Service đọc lại quyền trong transaction, có nhật ký.
   */
  @Post(':id/cleaned')
  @HttpCode(200)
  @Can(StaffPolicy, 'markRoomsCleaned')
  markCleaned(
    @CurrentUser() user: StaffUser,
    @Param('id', { schema: idSchema }) id: string,
    @Body({ schema: roomCleanedSchema }) body: RoomCleaned,
  ) {
    return this.cleaning.markCleaned(user, id, body.bookingRoomId);
  }
}
