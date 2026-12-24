import { z } from 'zod';

export const MAX_CHANNEL_THRESHOLD = 1000;

/** Ngưỡng đóng kênh của một kênh đang áp dụng. */
export interface ChannelThreshold {
  channelCode: string;
  channelName: string;
  /** Hạng còn từ số này trở xuống thì nhắc đóng kênh. `null` = không nhắc. */
  threshold: number | null;
}

/** Một hạng phòng cần nhắc đóng trên các kênh trong `channels`. */
export interface ChannelCloseAlert {
  roomTypeId: string;
  roomTypeCode: string;
  roomTypeName: string;
  /** Số phòng còn ít nhất trong 24 giờ tới. */
  roomsLeft: number;
  /** Đầu khối 30 phút đầu tiên chạm ngưỡng cao nhất trong `channels`. */
  firstAt: Date;
  channels: { channelCode: string; channelName: string; threshold: number }[];
}

// Bắt buộc gửi `threshold`: thiếu thì báo lỗi, không hiểu thành "tắt nhắc".
export const updateChannelThresholdSchema = z.strictObject({
  threshold: z.int().min(0).max(MAX_CHANNEL_THRESHOLD).nullable(),
});
export type UpdateChannelThreshold = z.infer<
  typeof updateChannelThresholdSchema
>;
