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
]);
export type PlatformCommand = z.infer<typeof platformCommandSchema>;
export type GrantPlatformAdmin = Extract<PlatformCommand, { command: 'grant' }>;

/** Tham số lệnh `npm run hotel:create`. */
export const createHotelSchema = z.strictObject({
  code: codeSchema,
  name: displayNameSchema,
});
export type CreateHotel = z.infer<typeof createHotelSchema>;
