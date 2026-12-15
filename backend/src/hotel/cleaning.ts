import { z } from 'zod';

/**
 * Phút dọn phòng giữa hai khách cùng phòng, từng khách sạn tự cấu hình
 * (docs/nghiep-vu-khach-san.md, mục 8, chốt 14/12/2026). Cột `hotels.cleaning_minutes`.
 */
export interface CleaningSettings {
  cleaningMinutes: number;
}

/**
 * Giống CHECK của database (0 đến 1440 phút, tức 24 giờ). Cận trên là trần kỹ thuật,
 * chủ dự án chưa chốt mức tối đa hay bước nhảy (5, 10 hay 30 phút).
 */
export const CLEANING_MINUTES_LIMITS = { min: 0, max: 1440 } as const;

const message = `Phút dọn phòng từ ${CLEANING_MINUTES_LIMITS.min} đến ${CLEANING_MINUTES_LIMITS.max}`;

export const updateCleaningSchema = z.strictObject({
  cleaningMinutes: z
    .int(message)
    .min(CLEANING_MINUTES_LIMITS.min, message)
    .max(CLEANING_MINUTES_LIMITS.max, message),
});
export type UpdateCleaning = z.infer<typeof updateCleaningSchema>;
