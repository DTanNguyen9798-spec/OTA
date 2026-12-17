import { z } from 'zod';
import { MAX_VND } from '../payment/payment.js';
import { codeSchema } from '../staff/staff.schemas.js';
import { channelCodeParamSchema } from './channel.schemas.js';

/** Mã khách sạn trên đường dẫn (như lúc đăng nhập). */
export const hotelCodeParamSchema = codeSchema;

export const SETTLEMENT_CYCLES = ['semi_monthly', 'monthly'] as const;

// Trần kỹ thuật theo cột `integer` của PostgreSQL, không phải quy tắc nghiệp vụ.
const INT32_MAX = 2_147_483_647;

const int = (text: string, max: number) =>
  z.int(text).min(0, text).max(max, text);

/**
 * Một dòng điều khoản mới của kênh cho một khách sạn, từ ngày hiệu lực.
 * Gửi **đủ** các trường; `null` = chưa biết (không điền 0 thay cho chưa biết).
 * Không có sửa, không có xoá: đổi điều khoản là thêm dòng mới từ ngày sau.
 */
export const createChannelTermsSchema = z.strictObject({
  channelCode: channelCodeParamSchema,
  effectiveFrom: z.iso.date('Ngày hiệu lực dạng YYYY-MM-DD'),
  /** 1620 = 16,2%. */
  commissionBps: int(
    'Hoa hồng tính theo phần vạn, số nguyên từ 0 đến 10000',
    10_000,
  ).nullable(),
  /** Phí mỗi booking, chỉ tính khi khách trả tiền tại khách sạn. */
  serviceFeeVnd: int(
    `Phí dịch vụ là số nguyên VND từ 0 đến ${MAX_VND}`,
    MAX_VND,
  ).nullable(),
  settlementCycle: z.enum(SETTLEMENT_CYCLES).nullable(),
  /** Huỷ miễn phí tới trước giờ vào bao nhiêu phút. 0 = tới đúng giờ vào. */
  freeCancelMinutes: int(
    'Hạn huỷ miễn phí là số phút nguyên, không âm',
    INT32_MAX,
  ).nullable(),
});
export type CreateChannelTerms = z.infer<typeof createChannelTermsSchema>;
