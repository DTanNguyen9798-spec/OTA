import type { NestApplicationOptions } from '@nestjs/common';

/**
 * Lúc tắt máy chủ, yêu cầu mới trên kết nối cũ nhận 503 và kết nối đóng lại. Thiếu tuỳ chọn
 * này thì proxy hay app cứ gọi tiếp trên kết nối đang mở là máy chủ không thoát: vẫn nhận
 * đơn trong khi phần báo quầy đã dừng. Yêu cầu đang chạy dở vẫn được làm xong.
 */
export const HTTP_OPTIONS = {
  return503OnClosing: true,
} satisfies NestApplicationOptions;
