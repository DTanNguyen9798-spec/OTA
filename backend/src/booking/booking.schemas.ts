import { z } from 'zod';
import { confirmEndedPeriodSchema } from '../settlement/settlement-period.js';
import { idSchema } from '../staff/staff.schemas.js';
import { BOOKING_STATUSES, STAY_TYPES } from './booking.service.js';

// Trần kỹ thuật chống gõ nhầm và truy vấn quá nặng, không phải quy định của khách sạn.
const MAX_ROOMS = 20;
const MAX_PERIOD_MS = 366 * 24 * 3_600_000;

// Bắt buộc kèm múi giờ: "14:00" trống không sẽ bị hiểu theo giờ của máy chủ.
export const instant = z.iso
  .datetime({
    offset: true,
    // Dừng ngay khi sai dạng, để bước kiểm khoảng thời gian không nhận phải chuỗi thô.
    abort: true,
    error: 'Giờ phải có dạng ISO 8601 kèm múi giờ',
  })
  .transform((value) => new Date(value));

export const notTooLong = (period: { startsAt: Date; endsAt: Date }) =>
  period.endsAt.getTime() - period.startsAt.getTime() <= MAX_PERIOD_MS;
export const TOO_LONG = 'Khoảng thời gian quá dài, hãy kiểm tra lại ngày';

export const availabilityQuerySchema = z
  .strictObject({ startsAt: instant, endsAt: instant })
  .refine(notTooLong, TOO_LONG);
export type AvailabilityQuery = z.infer<typeof availabilityQuerySchema>;

// Lưới tồn phòng: tối đa một tuần mỗi lần, để số ô không phình quá (48 block × hạng × ngày).
const MAX_INVENTORY_MS = 7 * 24 * 3_600_000;
export const inventoryQuerySchema = z
  .strictObject({ startsAt: instant, endsAt: instant })
  .refine(
    (p) => p.endsAt.getTime() - p.startsAt.getTime() <= MAX_INVENTORY_MS,
    'Lưới tồn phòng tối đa 7 ngày mỗi lần',
  );
export type InventoryQuery = z.infer<typeof inventoryQuerySchema>;

// Số điện thoại trong biệt danh do database từ chối.
export const guestNickname = z
  .string()
  .trim()
  .min(1)
  .max(50)
  .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Biệt danh chứa ký tự không hợp lệ');

export const holdSchema = z.strictObject({
  channelCode: z
    .string()
    .max(32)
    .regex(/^[a-z][a-z0-9_]*$/, 'Mã kênh không hợp lệ'),
  guestNickname: guestNickname.optional(),
  rooms: z
    .array(
      z
        .strictObject({
          roomTypeId: idSchema,
          stayType: z.enum(STAY_TYPES),
          startsAt: instant,
          endsAt: instant,
        })
        .refine(notTooLong, TOO_LONG),
    )
    .min(1)
    .max(MAX_ROOMS),
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type Hold = z.infer<typeof holdSchema>;

export const moveGuestSchema = z.strictObject({ roomId: idSchema });
export type MoveGuest = z.infer<typeof moveGuestSchema>;

// Viết hoa để "ab12" và "AB12" không thành hai đơn khác nhau.
const externalCode = z
  .string()
  .trim()
  .toUpperCase()
  .max(64)
  .regex(
    /^[A-Z0-9][A-Z0-9._/#-]*$/,
    'Mã đơn của kênh chỉ gồm chữ không dấu, số và . _ / # -',
  );

// .default({}): nhận cả request không có body.
export const confirmSchema = z
  .strictObject({ externalCode: externalCode.optional() })
  .default({});
export type Confirm = z.infer<typeof confirmSchema>;

/** Bổ sung mã đơn của kênh cho booking đã xác nhận mà quên nhập. */
export const externalCodeSchema = z.strictObject({ externalCode });
export type ExternalCode = z.infer<typeof externalCodeSchema>;

/** Đánh dấu hoặc bỏ đánh dấu đơn không hoàn tiền (mục 12, "Huỷ"). */
export const nonRefundableSchema = z.strictObject({
  nonRefundable: z.boolean(),
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type NonRefundable = z.infer<typeof nonRefundableSchema>;

/** Bên huỷ đơn (câu 70): khách sạn huỷ thì kênh không còn nợ tiền đơn không hoàn tiền. */
const cancelledBySchema = z.enum(['guest', 'hotel']);

/** Không gửi `cancelledBy` (app bản cũ) thì ghi là chưa biết và không hỏi kỳ đã qua. */
export const cancelSchema = z
  .strictObject({
    cancelledBy: cancelledBySchema.optional(),
    confirmEndedPeriod: confirmEndedPeriodSchema,
  })
  .prefault({});
export type Cancel = z.infer<typeof cancelSchema>;

/** Sửa bên huỷ của đơn đã huỷ. */
export const updateCancelledBySchema = z.strictObject({
  cancelledBy: cancelledBySchema,
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type UpdateCancelledBy = z.infer<typeof updateCancelledBySchema>;

export const assignRoomSchema = z.strictObject({ roomId: idSchema });
export type AssignRoom = z.infer<typeof assignRoomSchema>;

/** "Đã dọn xong": lượt trả quầy đang thấy trên màn hình (câu 101: A). */
export const roomCleanedSchema = z.strictObject({ bookingRoomId: idSchema });
export type RoomCleaned = z.infer<typeof roomCleanedSchema>;

export const checkInSchema = z
  .strictObject({ roomId: idSchema.optional() })
  .default({});
export type CheckIn = z.infer<typeof checkInSchema>;

export const extendSchema = z.strictObject({ endsAt: instant });
export type Extend = z.infer<typeof extendSchema>;

/**
 * Sửa lượt ở đã chốt (mục 11): bắt buộc lý do. Chỉ sửa giờ vào/ra dự kiến; phòng của
 * lượt đã nhận không đổi được (database chặn, chuyển phòng là mở lượt mới), tiền thì
 * chưa làm. Lý do ghi vào nhật ký: không ghi tên, số điện thoại hay giấy tờ khách.
 */
const reasonSchema = z
  .string()
  .trim()
  .min(1, 'Phải ghi lý do')
  .max(500)
  .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Lý do chứa ký tự không hợp lệ');

/**
 * "Khách đã ở xong" (câu 98: A): chọn phòng khách đã ở, bắt buộc lý do. Không nhận giờ: giờ
 * vào/ra lấy theo đơn. Lý do ghi vào nhật ký: không ghi tên, số điện thoại khách.
 */
export const completeStaySchema = z.strictObject({
  roomId: idSchema,
  reason: reasonSchema,
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type CompleteStay = z.infer<typeof completeStaySchema>;

export const amendStaySchema = z
  .strictObject({
    reason: reasonSchema,
    startsAt: instant.optional(),
    endsAt: instant.optional(),
    confirmEndedPeriod: confirmEndedPeriodSchema,
  })
  .refine(
    (body) => body.startsAt !== undefined || body.endsAt !== undefined,
    'Cần startsAt hoặc endsAt',
  )
  .refine(
    (body) => !body.startsAt || !body.endsAt || body.endsAt > body.startsAt,
    'endsAt phải sau startsAt',
  )
  // Gửi một giờ thì độ dài chỉ biết sau khi ghép với giá trị đang lưu: service kiểm lại.
  .refine(
    (body) =>
      !body.startsAt ||
      !body.endsAt ||
      notTooLong({ startsAt: body.startsAt, endsAt: body.endsAt }),
    TOO_LONG,
  );
export type AmendStay = z.infer<typeof amendStaySchema>;

export const walkInSchema = z.strictObject({
  roomId: idSchema,
  stayType: z.enum(STAY_TYPES),
  endsAt: instant,
  guestNickname: guestNickname.optional(),
});
export type WalkIn = z.infer<typeof walkInSchema>;

// Không có lọc theo biệt danh: địa chỉ URL bị ghi vào log.
export const bookingListSchema = z
  .strictObject({
    from: instant.optional(),
    to: instant.optional(),
    status: z.enum(BOOKING_STATUSES).optional(),
    unsettled: z
      .enum(['true', 'false'])
      .default('false')
      .transform((value) => value === 'true'),
    /** Đơn đang chờ lễ tân bấm nhận. */
    awaitingAck: z
      .enum(['true', 'false'])
      .default('false')
      .transform((value) => value === 'true'),
    limit: z.coerce.number().int().min(1).max(200).default(50),
    /** Id booking cuối của trang trước. */
    after: idSchema.optional(),
  })
  .superRefine(({ from, to, unsettled, awaitingAck }, ctx) => {
    const fail = (message: string) => ctx.addIssue({ code: 'custom', message });
    if (!from && !to) {
      if (!unsettled && !awaitingAck) {
        fail('Cần from và to, hoặc unsettled=true, hoặc awaitingAck=true');
      }
    } else if (!from || !to) {
      fail('from và to phải đi cùng nhau');
    } else if (to <= from) {
      fail('to phải sau from');
    } else if (!notTooLong({ startsAt: from, endsAt: to })) {
      fail(TOO_LONG);
    }
  });
export type BookingList = z.infer<typeof bookingListSchema>;
