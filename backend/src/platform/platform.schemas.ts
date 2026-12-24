import { z } from 'zod';
import { codeSchema, displayNameSchema } from '../staff/staff.schemas.js';

/** Tham số lệnh `npm run platform:admin`. Không nhận mật khẩu: phiên do máy chủ sinh. */
export const platformCommandSchema = z.discriminatedUnion('command', [
  z.strictObject({
    command: z.literal('grant'),
    code: codeSchema,
    displayName: displayNameSchema,
  }),
  z.strictObject({ command: z.literal('revoke'), code: codeSchema }),
  z.strictObject({
    command: z.literal('hotel'),
    action: z.literal('create'),
    code: codeSchema,
    name: displayNameSchema,
  }),
]);
export type PlatformCommand = z.infer<typeof platformCommandSchema>;
export type GrantPlatformAdmin = Extract<PlatformCommand, { command: 'grant' }>;
export type CreateHotel = Extract<PlatformCommand, { command: 'hotel' }>;

/** Đổi tham số dòng lệnh thành đầu vào cho `platformCommandSchema`. */
export function platformCommandInput(args: string[]): Record<string, unknown> {
  if (args[0] === 'hotel') {
    const [command, action, code, name, ...extra] = args;
    // Thừa tham số thường do quên ngoặc kép quanh tên: từ chối, không tạo với tên bị cụt.
    return { command, action, code, name, ...(extra.length > 0 && { extra }) };
  }
  const [command, code, displayName] = args;
  return command === 'revoke'
    ? { command, code }
    : { command, code, displayName };
}
