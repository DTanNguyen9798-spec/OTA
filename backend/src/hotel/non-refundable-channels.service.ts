import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  NON_REFUNDABLE_EXCLUDED_CHANNELS,
  type NonRefundableChannel,
} from './non-refundable-channels.js';

const LIST_SQL = `
SELECT c.code, c.name, c.is_active AS "isActive",
  n.channel_code IS NOT NULL AS enabled
FROM channels c
LEFT JOIN hotel_non_refundable_channels n
  ON n.channel_code = c.code AND n.hotel_id = $1
WHERE c.code <> ALL ($2::text[])
ORDER BY c.is_active DESC, lower(c.name), c.code`;

/**
 * Danh sách kênh Chủ cho đánh dấu không hoàn tiền. Không nhận `hotelId` từ client. Tắt kênh
 * chỉ chặn đánh dấu mới: đơn đã đánh dấu giữ nguyên và vẫn bỏ đánh dấu được.
 */
@Injectable()
export class NonRefundableChannelsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  list(actor: StaffUser): Promise<NonRefundableChannel[]> {
    return this.db.query<NonRefundableChannel>(LIST_SQL, [
      actor.hotelId,
      NON_REFUNDABLE_EXCLUDED_CHANNELS,
    ]);
  }

  /** Chỉ ghi nhật ký khi có đổi thật. Trả danh sách mới. */
  update(
    actor: StaffUser,
    code: string,
    enabled: boolean,
  ): Promise<NonRefundableChannel[]> {
    if (NON_REFUNDABLE_EXCLUDED_CHANNELS.includes(code)) {
      throw new BadRequestException(
        'Kênh này không đánh dấu không hoàn tiền được',
      );
    }
    return this.db.transaction(async (tx: pg.ClientBase) => {
      const { rowCount: found } = await tx.query(
        'SELECT 1 FROM channels WHERE code = $1',
        [code],
      );
      if (!found) throw new NotFoundException('Không tìm thấy kênh');
      const { rowCount: changed } = await tx.query(
        enabled
          ? `INSERT INTO hotel_non_refundable_channels (hotel_id, channel_code)
             VALUES ($1, $2) ON CONFLICT DO NOTHING`
          : `DELETE FROM hotel_non_refundable_channels
             WHERE hotel_id = $1 AND channel_code = $2`,
        [actor.hotelId, code],
      );
      if (changed) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'hotel.non_refundable_channel_updated',
          target: { type: 'hotel', id: actor.hotelId },
          details: { channelCode: code, from: !enabled, to: enabled },
        });
      }
      const { rows } = await tx.query<NonRefundableChannel>(LIST_SQL, [
        actor.hotelId,
        NON_REFUNDABLE_EXCLUDED_CHANNELS,
      ]);
      return rows;
    });
  }
}
