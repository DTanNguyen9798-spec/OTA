import { z } from 'zod';

/**
 * Kênh mà khách sạn cho đánh dấu đơn không hoàn tiền (docs/nghiep-vu-khach-san.md mục 8,
 * câu 52 chốt 22/12/2026). Bảng `hotel_non_refundable_channels`: có dòng là đang bật.
 */
export interface NonRefundableChannel {
  code: string;
  name: string;
  /** Kênh còn nhận đơn mới hay không (quản trị hệ thống bật/tắt). */
  isActive: boolean;
  enabled: boolean;
}

/**
 * Kênh không bao giờ đánh dấu được, trùng CHECK của bảng: `direct` (app Khách, cọc hoàn theo
 * quy tắc riêng) và `walk_in` (khách tại quầy đã nhận phòng). Tự chọn, chưa hỏi chủ dự án.
 */
export const NON_REFUNDABLE_EXCLUDED_CHANNELS = ['direct', 'walk_in'];

export const updateNonRefundableChannelSchema = z.strictObject({
  enabled: z.boolean(),
});
export type UpdateNonRefundableChannel = z.infer<
  typeof updateNonRefundableChannelSchema
>;
