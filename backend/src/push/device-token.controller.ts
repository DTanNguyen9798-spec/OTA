import { Body, Controller, Delete, HttpCode, Put } from '@nestjs/common';
import { CurrentUser } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { z } from 'zod';
import { DatabaseService } from '../database/database.service.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';

export const registerDeviceSchema = z.strictObject({
  // Token FCM: chữ, số và vài dấu. Không kiểm kỹ hơn vì Google không công bố định dạng.
  token: z
    .string()
    .min(20)
    .max(4096)
    .regex(/^[A-Za-z0-9_:\-.]+$/),
  platform: z.enum(['android', 'ios', 'web']),
});
export type RegisterDevice = z.infer<typeof registerDeviceSchema>;

/**
 * Máy lễ tân đăng ký nhận thông báo đơn mới qua FCM (app đóng vẫn báo). Cùng quyền với kênh
 * WebSocket. Token gắn với phiên đăng nhập đang dùng.
 */
@Controller('device-tokens')
@Can(StaffPolicy, 'operateBookings')
export class DeviceTokenController {
  constructor(private readonly db: DatabaseService) {}

  /** Gọi sau mỗi lần đăng nhập và mỗi khi FCM đổi token. Gọi lại nhiều lần vẫn đúng. */
  @Put('current')
  @HttpCode(204)
  async register(
    @CurrentUser() user: StaffUser,
    @Body({ schema: registerDeviceSchema }) body: RegisterDevice,
  ): Promise<void> {
    await this.db.transaction(async (tx) => {
      // Một phiên một máy: token cũ của phiên (FCM vừa đổi token) không còn dùng.
      await tx.query(
        'DELETE FROM device_tokens WHERE session_id = $1 AND token <> $2',
        [user.sessionId, body.token],
      );
      // Máy đổi người đăng nhập: dòng chuyển sang người mới, người cũ thôi nhận trên máy này.
      await tx.query(
        `INSERT INTO device_tokens (token, hotel_id, staff_id, session_id, platform)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (token) DO UPDATE SET hotel_id = EXCLUDED.hotel_id,
           staff_id = EXCLUDED.staff_id, session_id = EXCLUDED.session_id,
           platform = EXCLUDED.platform, updated_at = now()`,
        [body.token, user.hotelId, user.id, user.sessionId, body.platform],
      );
    });
  }

  /** Gọi trước khi đăng xuất. Không có gì để xoá vẫn trả 204. */
  @Delete('current')
  @HttpCode(204)
  async remove(@CurrentUser() user: StaffUser): Promise<void> {
    await this.db.query('DELETE FROM device_tokens WHERE session_id = $1', [
      user.sessionId,
    ]);
  }
}
