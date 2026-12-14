/**
 * Ba quy tắc nhận khách đặt trên app, từng khách sạn tự cài (docs/nghiep-vu-khach-san.md,
 * mục 1). Cùng tên và cùng nghĩa với `BookingRules` trong `stay_window.dart` của app Khách.
 * Nhân viên đặt tại quầy không bị các giới hạn này.
 */
export interface BookingRules {
  /** "Theo giờ": số giờ tối đa một lượt. */
  maxHours: number;
  /** Số ngày đặt trước được, tính cả hôm nay. */
  bookableDays: number;
  /** "Theo ngày": giờ vào trễ nhất, đếm từ 00:00 của ngày đặt. 27 là 03:00 sáng hôm sau. */
  dayLastStartHour: number;
}

/** Mức chủ dự án chốt 14/12/2026, cũng là mặc định của cột trong database. */
export const DEFAULT_BOOKING_RULES: Readonly<BookingRules> = {
  maxHours: 8,
  bookableDays: 3,
  dayLastStartHour: 27,
};

/**
 * Khoảng hợp lệ, giống CHECK của database. dayLastStartHour: không sớm hơn giờ vào theo
 * ngày (14:00), và trước giờ trả phòng 12:00 hôm sau (app tính giờ vào trước 12:00 là
 * thuộc ngày hôm trước). maxHours: ít nhất 1 giờ như app. Các cận trên còn lại là trần
 * kỹ thuật, chưa phải quy định của chủ dự án.
 */
export const BOOKING_RULE_LIMITS = {
  maxHours: { min: 1, max: 24 },
  bookableDays: { min: 1, max: 30 },
  dayLastStartHour: { min: 14, max: 35 },
} as const satisfies Record<keyof BookingRules, { min: number; max: number }>;

/** Đọc quy tắc từ bảng hotels, dùng với bí danh `h`. */
export const BOOKING_RULES_SELECT = `json_build_object(
  'maxHours', h.guest_max_hours,
  'bookableDays', h.guest_bookable_days,
  'dayLastStartHour', h.guest_day_last_start_hour
)`;
