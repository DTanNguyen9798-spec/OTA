import { z } from 'zod';

/** Trần kỹ thuật một lần tải, không phải quy định. Quá thì báo `truncated`. */
export const PENDING_DECLARATION_LIMIT = 100;

/** `current` khách đang ở (mặc định), `past` khách đã trả phòng (chủ, quản lý). */
export const pendingDeclarationSchema = z.strictObject({
  scope: z.enum(['current', 'past']).optional(),
});
export type PendingDeclarationQuery = z.infer<typeof pendingDeclarationSchema>;
