import { z } from 'zod';
import { channelCodeParamSchema } from './channel.schemas.js';

// Khớp CHECK của bảng `channel_senders`.
const DOMAIN =
  '([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])';
const ADDRESS_MESSAGE = 'Địa chỉ email người gửi không hợp lệ';
const DOMAIN_MESSAGE = 'Tên miền DKIM không hợp lệ, ví dụ đúng: kenh.vn';

/**
 * Lúc khai và lúc đọc thư phải dùng chung hàm này. Bỏ qua hoa thường cả phần trước `@`:
 * các hộp thư thật đều làm vậy.
 */
export const normalizeSenderAddress = (address: string) =>
  address.trim().toLowerCase();

const address = z
  .string(ADDRESS_MESSAGE)
  .transform(normalizeSenderAddress)
  .pipe(
    z
      .string()
      .max(254, ADDRESS_MESSAGE)
      .regex(
        new RegExp(`^[a-z0-9.!#$%&'*+/=?^_\`{|}~-]{1,64}@${DOMAIN}$`),
        ADDRESS_MESSAGE,
      ),
  );

const dkimDomain = z
  .string(DOMAIN_MESSAGE)
  .transform((v) => v.trim().toLowerCase())
  .pipe(
    z
      .string()
      .max(253, DOMAIN_MESSAGE)
      .regex(new RegExp(`^${DOMAIN}$`), DOMAIN_MESSAGE),
  );

export const createChannelSenderSchema = z.strictObject({
  channelCode: channelCodeParamSchema,
  /** Địa chỉ `From` của thư kênh gửi, không kèm tên hiển thị. */
  address,
  /** Tên miền ký DKIM. Bắt buộc, không tự suy từ địa chỉ. */
  dkimDomain,
});
export type CreateChannelSender = z.infer<typeof createChannelSenderSchema>;

/** Không đổi được kênh và địa chỉ: khai sai thì tắt dòng đó và khai dòng mới. */
export const updateChannelSenderSchema = z
  .strictObject({ dkimDomain, isActive: z.boolean() })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateChannelSender = z.infer<typeof updateChannelSenderSchema>;
