import { NotFoundException } from '@nestjs/common';

/**
 * Khách sạn nhận đặt trên app: đã gán khu vực (lên app), đã có mã khách sạn, có phòng
 * đang hoạt động và có nhân viên nhận đơn được (quyền operateBookings). Điều kiện SQL,
 * dùng với bí danh `h` cho bảng hotels. Tìm phòng và giữ chỗ phải dùng chung điều kiện này.
 */
export const ELIGIBLE_HOTEL = `
  h.area_id IS NOT NULL AND h.code IS NOT NULL
  AND EXISTS (SELECT 1 FROM rooms r WHERE r.hotel_id = h.id AND r.is_active)
  AND EXISTS (
    SELECT 1 FROM staff s
    WHERE s.hotel_id = h.id AND s.is_active
      AND s.role IN ('owner', 'manager', 'receptionist')
  )`;

/** Không nói rõ là không có hay chưa nhận đặt. `errorCode` không đổi. */
export const hotelNotFound = () =>
  new NotFoundException({
    statusCode: 404,
    message: 'Không tìm thấy khách sạn',
    errorCode: 'hotel_not_found',
  });
