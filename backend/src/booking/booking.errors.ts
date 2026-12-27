import {
  BadRequestException,
  ConflictException,
  ServiceUnavailableException,
} from '@nestjs/common';
import pg from 'pg';
import {
  isPeriodLockedError,
  periodLocked,
} from '../settlement/settlement-period.js';

// Ràng buộc trong database -> thông báo cho người dùng.
const CONFLICTS: Record<string, string> = {
  room_availability_capacity: 'Hạng phòng đã hết trong khung giờ này',
  bookings_cancel_after_check_in: 'Khách đã nhận phòng, không thể huỷ booking',
  bookings_status_transition: 'Booking không còn ở trạng thái cho phép',
  bookings_non_refundable_channel:
    'Chủ khách sạn không bật không hoàn tiền cho kênh này',
  bookings_external_code_key: 'Mã đơn của kênh đã có ở một booking khác',
  booking_rooms_no_overlap: 'Phòng đã có khách trong khung giờ này',
  booking_rooms_one_guest_in_room: 'Phòng đang có khách chưa trả',
  booking_rooms_room_active: 'Phòng đang ngừng hoạt động',
  booking_rooms_check_in_before_end:
    'Đã hết giờ đặt, hãy chốt khách không đến rồi tạo lượt mới',
};
const BAD_REQUESTS: Record<string, string> = {
  bookings_nickname_no_phone: 'Biệt danh không được chứa số điện thoại',
  bookings_full_name_no_phone: 'Họ tên không được chứa số điện thoại',
  bookings_channel_active: 'Kênh này đã tắt, không nhận booking mới',
  booking_rooms_max_length: 'Thời gian ở quá dài, hãy kiểm tra lại ngày',
  booking_rooms_check_in_not_too_early:
    'Giờ nhận phòng quá sớm so với giờ đặt, hãy kiểm tra lại ngày',
};
/** Ràng buộc mà app cần nhận ra, không chỉ hiện chữ. `errorCode` không đổi. */
const ERROR_CODES: Record<string, string> = {
  room_availability_capacity: 'sold_out',
};
export const NO_CHECKIN_CODE = 'bookings_checkin_code_available';
const FOREIGN_KEY_VIOLATION = '23503';

/** Không nói rõ là của khách sạn khác hay không tồn tại. */
export const UNKNOWN_REFERENCE =
  'Khách sạn, kênh, hạng phòng hoặc phòng không tồn tại';

/** Khung giờ khách không tự đặt được (guest-window.ts). `errorCode` không đổi. */
export const invalidWindow = () =>
  new BadRequestException({
    statusCode: 400,
    message: 'Khung giờ này không đặt được trên app',
    errorCode: 'invalid_window',
  });

/**
 * Đổi hạng phòng (RoomSetupService.updateRoom) vừa commit trong lúc chờ khoá room_types: hạng
 * đã khoá là hạng cũ. Khoá thêm hạng mới lúc này sẽ ngược thứ tự id, nên báo thử lại.
 */
export const roomChanged = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Phòng vừa được đổi hạng, hãy thử lại',
    errorCode: 'room_changed',
  });

export async function translateErrors<T>(work: () => Promise<T>): Promise<T> {
  try {
    return await work();
  } catch (error) {
    if (!(error instanceof pg.DatabaseError)) throw error;
    if (isPeriodLockedError(error)) throw periodLocked(undefined, error);
    const constraint = error.constraint ?? '';
    if (CONFLICTS[constraint]) {
      const errorCode = ERROR_CODES[constraint];
      throw new ConflictException(
        errorCode
          ? { statusCode: 409, message: CONFLICTS[constraint], errorCode }
          : CONFLICTS[constraint],
        { cause: error },
      );
    }
    if (BAD_REQUESTS[constraint]) {
      throw new BadRequestException(BAD_REQUESTS[constraint], { cause: error });
    }
    if (constraint === NO_CHECKIN_CODE) {
      throw new ServiceUnavailableException(
        'Chưa cấp được mã check-in, hãy thử lại',
        { cause: error },
      );
    }
    if (error.code === FOREIGN_KEY_VIOLATION) {
      throw new BadRequestException(UNKNOWN_REFERENCE, { cause: error });
    }
    throw error;
  }
}
