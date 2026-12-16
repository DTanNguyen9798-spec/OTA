import { z } from 'zod';

/**
 * Cài đặt báo lại bằng tin nhắn của một khách sạn (bảng `hotel_alert_settings`,
 * docs/thiet-ke-nhan-don.md mục 2 và 6). Không có dòng cũng là tắt.
 */
export interface AlertSettingsView {
  enabled: boolean;
  /** Chỉ báo lại cho đơn bắt đầu chờ sau thời điểm này. */
  enabledAt: Date | null;
  /** Hạn mức riêng của khách sạn; `null` là theo cấu hình máy chủ. */
  dailyLimit: number | null;
  /** `ALERT_DAILY_LIMIT` của máy chủ. */
  defaultDailyLimit: number;
  /** Hạn mức đang áp dụng. */
  effectiveDailyLimit: number;
  /** Tin đã tính vào hạn mức hôm nay (theo múi giờ khách sạn): đang gửi, đã nhận, chưa rõ. */
  usedToday: number;
  /** Đang bật mà đã dùng hết hạn mức hôm nay: tin nhắn dự phòng đang tắt, chuông vẫn reo. */
  limitReached: boolean;
  /** false: máy chủ chưa có nhà cung cấp (`ALERT_PROVIDER=none`), bật lên cũng chưa gửi. */
  providerConfigured: boolean;
}

/**
 * Đếm tin đã tính vào hạn mức hôm nay của khách sạn `$1`, ngày theo múi giờ `$2`. Dùng chung
 * cho worker và API để hai bên đếm giống nhau. Tin đang gửi và chưa rõ kết quả cũng tính,
 * vì có thể đã tốn tiền.
 */
export const USED_TODAY_SQL = `SELECT count(*)::int AS used FROM alert_messages
  WHERE hotel_id = $1 AND status IN ('sending', 'accepted', 'unknown')
    AND sending_at >= date_trunc('day', now() AT TIME ZONE $2) AT TIME ZONE $2`;

/** Giống CHECK của database. Cận trên là trần kỹ thuật, chủ dự án chưa chốt (Q8). */
export const DAILY_LIMIT_BOUNDS = { min: 0, max: 1000 } as const;

const limitMessage = `Hạn mức tin mỗi ngày từ ${DAILY_LIMIT_BOUNDS.min} đến ${DAILY_LIMIT_BOUNDS.max}`;

export const updateAlertSettingsSchema = z
  .strictObject({
    enabled: z.boolean(),
    /** `null`: về theo cấu hình máy chủ. */
    dailyLimit: z
      .int(limitMessage)
      .min(DAILY_LIMIT_BOUNDS.min, limitMessage)
      .max(DAILY_LIMIT_BOUNDS.max, limitMessage)
      .nullable(),
  })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateAlertSettings = z.infer<typeof updateAlertSettingsSchema>;
