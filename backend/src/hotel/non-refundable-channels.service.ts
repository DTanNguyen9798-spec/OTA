import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type {
  NonRefundableChannel,
  UpdateNonRefundableChannel,
} from './non-refundable-channels.js';

const VIEW = `c.code, c.name, c.is_active AS "isActive",
  non_refundable_allowed($1, c.code) AS enabled`;

/** Trùng CHECK `hotel_non_refundable_channels_not_system`. */
const SYSTEM_CHANNELS = ['direct', 'walk_in'];

/**
 * Kênh được đánh dấu đơn "không hoàn tiền" của khách sạn người đăng nhập (câu 52). Quy tắc
 * mặc định và chỗ chặn nằm trong database (migration kenh-khong-hoan-tien). Tắt kênh không
 * đụng đơn đã đánh dấu.
 */
@Injectable()
export class NonRefundableChannelsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Kênh đang bật trước, rồi theo tên. */
  list(actor: StaffUser): Promise<NonRefundableChannel[]> {
    return this.db.query<NonRefundableChannel>(
      `SELECT ${VIEW} FROM channels c WHERE c.code <> ALL ($2)
       ORDER BY c.is_active DESC, lower(c.name), c.code`,
      [actor.hotelId, SYSTEM_CHANNELS],
    );
  }

  /** Chỉ ghi nhật ký khi có đổi thật, kèm giá trị cũ và mới. */
  update(
    actor: StaffUser,
    code: string,
    input: UpdateNonRefundableChannel,
  ): Promise<NonRefundableChannel> {
    if (SYSTEM_CHANNELS.includes(code)) {
      throw new BadRequestException(
        'Kênh app Khách và kênh tại quầy không áp dụng không hoàn tiền',
      );
    }
    return this.db.transaction(async (tx) => {
      // Khoá nhân viên trước mọi khoá khác, xem `lockActor`.
      if (
        !this.policy.manageNonRefundableChannels(await lockActor(tx, actor))
      ) {
        throw new ForbiddenException('Chỉ Chủ được chọn kênh không hoàn tiền');
      }
      // Cùng khoá với trigger `bookings_non_refundable_channel`: chờ các lượt đánh dấu đang
      // dở, và hai lần đổi cùng lúc không ghi nhật ký sai giá trị cũ. Khoá trước khi đọc.
      await tx.query(
        `SELECT pg_advisory_xact_lock(
           hashtextextended('non_refundable_channel:' || $1 || ':' || $2, 0))`,
        [actor.hotelId, code],
      );
      const { rows } = await tx.query<NonRefundableChannel>(
        `SELECT ${VIEW} FROM channels c WHERE c.code = $2`,
        [actor.hotelId, code],
      );
      if (rows.length === 0) {
        throw new NotFoundException('Không tìm thấy kênh');
      }
      const channel = rows[0];
      if (channel.enabled === input.enabled) return channel;
      await tx.query(
        `INSERT INTO hotel_non_refundable_channels (hotel_id, channel_code, enabled)
         VALUES ($1, $2, $3)
         ON CONFLICT (hotel_id, channel_code) DO UPDATE SET enabled = EXCLUDED.enabled`,
        [actor.hotelId, code, input.enabled],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.non_refundable_channel_updated',
        target: { type: 'hotel', id: actor.hotelId },
        details: {
          channelCode: code,
          enabledFrom: channel.enabled,
          enabledTo: input.enabled,
        },
      });
      return { ...channel, enabled: input.enabled };
    });
  }
}
