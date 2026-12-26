import { z } from 'zod';
import { STAFF_PERMISSIONS, STAFF_ROLES } from './staff.types.js';

export const codeSchema = z
  .string()
  .trim()
  .toUpperCase()
  .regex(
    /^[A-Z][A-Z0-9]{1,15}$/,
    'Mã gồm 2-16 chữ cái hoặc số, bắt đầu bằng chữ',
  );
// NFC: cùng một chữ có dấu nhưng bàn phím Windows và điện thoại có thể gửi chuỗi byte khác nhau.
const password = z.string().normalize('NFC').min(1).max(128);
export const displayNameSchema = z
  .string()
  .trim()
  .min(1)
  .max(100)
  .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Tên chứa ký tự không hợp lệ');
const code = codeSchema;
const displayName = displayNameSchema;
const role = z.enum(STAFF_ROLES);

// PostgreSQL so uuid không phân biệt hoa thường còn JavaScript thì có: chuẩn hoá ngay từ cửa.
export const idSchema = z.uuid().toLowerCase();

export const permissionSchema = z.enum(STAFF_PERMISSIONS);

export const loginSchema = z.strictObject({
  hotelCode: code,
  staffCode: code,
  password,
});
export type Login = z.infer<typeof loginSchema>;

export const changePasswordSchema = z.strictObject({
  currentPassword: password,
  newPassword: password.min(8, 'Mật khẩu mới phải có ít nhất 8 ký tự'),
});
export type ChangePassword = z.infer<typeof changePasswordSchema>;

export const createStaffSchema = z.strictObject({ code, displayName, role });
export type CreateStaff = z.infer<typeof createStaffSchema>;

export const updateStaffSchema = z
  .strictObject({ displayName, role, isActive: z.boolean() })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateStaff = z.infer<typeof updateStaffSchema>;

export const ownerSchema = z.strictObject({
  hotelCode: code,
  staffCode: code,
  displayName,
  hotelId: idSchema.optional(),
});
export type ProvisionOwner = z.infer<typeof ownerSchema>;

export const auditQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(200).default(50),
  before: z
    .string()
    .regex(/^[0-9]{1,18}$/)
    .optional(),
});
export type AuditQuery = z.infer<typeof auditQuerySchema>;
