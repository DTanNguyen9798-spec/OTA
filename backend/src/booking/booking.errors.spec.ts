import {
  BadRequestException,
  ConflictException,
  ServiceUnavailableException,
} from '@nestjs/common';
import pg from 'pg';
import { describe, expect, it, vi } from 'vitest';
import {
  invalidWindow,
  NO_CHECKIN_CODE,
  translateErrors,
  UNKNOWN_REFERENCE,
} from './booking.errors.js';

function dbError(constraint?: string, code = '23514'): pg.DatabaseError {
  const error = new pg.DatabaseError('loi database', 0, 'error');
  error.code = code;
  if (constraint !== undefined) error.constraint = constraint;
  return error;
}

async function caught(work: () => Promise<unknown>): Promise<unknown> {
  try {
    await translateErrors(work);
  } catch (error) {
    return error;
  }
  throw new Error('translateErrors khong nem loi');
}

describe('invalidWindow', () => {
  it('trả BadRequest 400 với errorCode invalid_window', () => {
    const error = invalidWindow();
    expect(error).toBeInstanceOf(BadRequestException);
    expect(error.getStatus()).toBe(400);
    expect(error.getResponse()).toEqual({
      statusCode: 400,
      message: 'Khung giờ này không đặt được trên app',
      errorCode: 'invalid_window',
    });
  });

  it('mỗi lần gọi tạo đối tượng mới', () => {
    expect(invalidWindow()).not.toBe(invalidWindow());
  });
});

describe('translateErrors', () => {
  it('trả nguyên kết quả khi không lỗi và gọi work đúng một lần', async () => {
    const work = vi.fn().mockResolvedValue({ id: 'b1' });
    await expect(translateErrors(work)).resolves.toEqual({ id: 'b1' });
    expect(work).toHaveBeenCalledTimes(1);
  });

  it('ném lại nguyên lỗi không phải của database', async () => {
    const original = new Error('khac');
    const error = await caught(() => Promise.reject(original));
    expect(error).toBe(original);
  });

  it('ném lại nguyên HttpException có sẵn', async () => {
    const original = invalidWindow();
    const error = await caught(() => Promise.reject(original));
    expect(error).toBe(original);
  });

  it.each([
    ['room_availability_capacity', 'Hạng phòng đã hết trong khung giờ này'],
    ['booking_rooms_no_overlap', 'Phòng đã có khách trong khung giờ này'],
    ['bookings_status_transition', 'Booking không còn ở trạng thái cho phép'],
    ['bookings_external_code_key', 'Mã đơn của kênh đã có ở một booking khác'],
  ])('ràng buộc %s thành Conflict 409', async (constraint, message) => {
    const original = dbError(constraint);
    const error = await caught(() => Promise.reject(original));
    expect(error).toBeInstanceOf(ConflictException);
    const http = error as ConflictException;
    expect(http.getStatus()).toBe(409);
    expect(http.message).toBe(message);
    expect(http.cause).toBe(original);
  });

  it('hết phòng kèm errorCode sold_out để app Đối tác nói rõ vì sao', async () => {
    const error = await caught(() =>
      Promise.reject(dbError('room_availability_capacity')),
    );
    expect((error as ConflictException).getResponse()).toEqual({
      statusCode: 409,
      message: 'Hạng phòng đã hết trong khung giờ này',
      errorCode: 'sold_out',
    });
  });

  it.each([
    ['bookings_nickname_no_phone', 'Biệt danh không được chứa số điện thoại'],
    ['bookings_channel_active', 'Kênh này đã tắt, không nhận booking mới'],
    ['booking_rooms_max_length', 'Thời gian ở quá dài, hãy kiểm tra lại ngày'],
  ])('ràng buộc %s thành BadRequest 400', async (constraint, message) => {
    const original = dbError(constraint);
    const error = await caught(() => Promise.reject(original));
    expect(error).toBeInstanceOf(BadRequestException);
    const http = error as BadRequestException;
    expect(http.getStatus()).toBe(400);
    expect(http.message).toBe(message);
    expect(http.cause).toBe(original);
  });

  it('hết mã check-in thành ServiceUnavailable 503', async () => {
    const original = dbError(NO_CHECKIN_CODE);
    const error = await caught(() => Promise.reject(original));
    expect(error).toBeInstanceOf(ServiceUnavailableException);
    const http = error as ServiceUnavailableException;
    expect(http.getStatus()).toBe(503);
    expect(http.message).toBe('Chưa cấp được mã check-in, hãy thử lại');
    expect(http.cause).toBe(original);
  });

  it('vi phạm khoá ngoại (23503) không rõ ràng buộc thành BadRequest chung', async () => {
    const original = dbError('bookings_hotel_id_fkey', '23503');
    const error = await caught(() => Promise.reject(original));
    expect(error).toBeInstanceOf(BadRequestException);
    const http = error as BadRequestException;
    expect(http.message).toBe(UNKNOWN_REFERENCE);
    expect(http.cause).toBe(original);
  });

  it('ràng buộc đã biết được ưu tiên hơn mã khoá ngoại', async () => {
    const error = await caught(() =>
      Promise.reject(dbError('room_availability_capacity', '23503')),
    );
    expect(error).toBeInstanceOf(ConflictException);
  });

  it('lỗi database không có constraint và không phải khoá ngoại thì ném lại nguyên', async () => {
    const original = dbError(undefined, '40001');
    const error = await caught(() => Promise.reject(original));
    expect(error).toBe(original);
  });

  it('ràng buộc lạ ngoài danh sách thì ném lại nguyên', async () => {
    const original = dbError('bang_khac_check', '23514');
    const error = await caught(() => Promise.reject(original));
    expect(error).toBe(original);
  });
});
