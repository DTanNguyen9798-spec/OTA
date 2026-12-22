import { z } from 'zod';

/** Một kênh trong màn cài đặt "không hoàn tiền" của Chủ. Không có `direct`, `walk_in`. */
export interface NonRefundableChannel {
  code: string;
  name: string;
  /** Kênh còn nhận đơn mới. Kênh đã tắt vẫn hiện: đơn cũ của nó còn đánh dấu được. */
  isActive: boolean;
  /** Được đánh dấu đơn không hoàn tiền. Chủ chưa chỉnh thì `true`. */
  enabled: boolean;
}

export const updateNonRefundableChannelSchema = z.strictObject({
  enabled: z.boolean(),
});
export type UpdateNonRefundableChannel = z.infer<
  typeof updateNonRefundableChannelSchema
>;
