import {
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import {
  overstayBlocksSql,
  readOverstayHoldMinutes,
} from '../booking/overstay.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type {
  ChannelCloseAlert,
  ChannelThreshold,
  UpdateChannelThreshold,
} from './channel-thresholds.js';

/** Kênh áp dụng: đang bật, không phải kênh hệ thống, không phải kênh nhắn tin. */
const APPLICABLE = `c.is_active AND NOT c.is_messaging
  AND c.code NOT IN ('direct', 'walk_in')`;

// $1 = khách sạn.
const THRESHOLDS = `
  SELECT c.code AS "channelCode", c.name AS "channelName", t.threshold
  FROM channels c
  LEFT JOIN hotel_channel_thresholds t ON t.channel_code = c.code AND t.hotel_id = $1
  WHERE ${APPLICABLE}`;

const channelMissing = () =>
  new NotFoundException({
    statusCode: 404,
    message: 'Không tìm thấy kênh',
    errorCode: 'channel_not_found',
  });

/**
 * Ngưỡng đóng kênh của khách sạn người đăng nhập (chủ dự án chốt 24/12/2026). Chỉ nhắc lễ
 * tân, không tự đóng kênh, không đổi tồn phòng hay giữ chỗ.
 */
@Injectable()
export class ChannelThresholdsService {
  /** Cùng số phút với BookingService, để ra cùng số phòng trống. */
  private readonly overstayMinutes = readOverstayHoldMinutes(process.env);

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageChannelThresholds(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa ngưỡng đóng kênh');
    }
  }

  list(actor: StaffUser): Promise<ChannelThreshold[]> {
    return this.db.query<ChannelThreshold>(
      `${THRESHOLDS} ORDER BY lower(c.name), c.code`,
      [actor.hotelId],
    );
  }

  /** Chỉ ghi nhật ký khi có đổi thật, kèm giá trị cũ và mới. */
  update(
    actor: StaffUser,
    channelCode: string,
    input: UpdateChannelThreshold,
  ): Promise<ChannelThreshold> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      // Hai người sửa cùng lúc thì xếp hàng, nhật ký không sai giá trị cũ. Khoá dòng khách
      // sạn vì kênh chưa đặt ngưỡng thì chưa có dòng để khoá.
      await tx.query('SELECT 1 FROM hotels WHERE id = $1 FOR NO KEY UPDATE', [
        actor.hotelId,
      ]);
      const { rows } = await tx.query<ChannelThreshold>(
        `${THRESHOLDS} AND c.code = $2`,
        [actor.hotelId, channelCode],
      );
      if (rows.length === 0) throw channelMissing();
      const from = rows[0].threshold;
      const to = input.threshold;
      if (from === to) return rows[0];
      if (to === null) {
        await tx.query(
          `DELETE FROM hotel_channel_thresholds WHERE hotel_id = $1 AND channel_code = $2`,
          [actor.hotelId, channelCode],
        );
      } else {
        await tx.query(
          `INSERT INTO hotel_channel_thresholds (hotel_id, channel_code, threshold)
           VALUES ($1, $2, $3)
           ON CONFLICT (hotel_id, channel_code) DO UPDATE SET threshold = EXCLUDED.threshold`,
          [actor.hotelId, channelCode, to],
        );
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.channel_threshold_updated',
        target: { type: 'hotel', id: actor.hotelId },
        details: { channelCode, thresholdFrom: from, thresholdTo: to },
      });
      return { ...rows[0], threshold: to };
    });
  }

  /**
   * Hạng phòng cần nhắc đóng, theo từng khối 30 phút từ khối đang chạy tới hết 24 giờ.
   *
   * Số còn lại ở mỗi khối cùng cách tính với `BookingService.findAvailability` (số nhân viên
   * thấy): phòng hoạt động trừ đã bán, đang giữ, `blocked` và phòng khách ở quá giờ. KHÔNG
   * trừ khoá tạm phòng và số phòng mở bán: hai thứ đó chỉ chặn app Khách, kênh vẫn bán được
   * (docs/nghiep-vu-khach-san.md mục 8). Chỉ đọc: chỗ giữ quá hạn chưa nhả thì cộng trả lại
   * ở đây (như app Khách) thay vì gọi `releaseExpiredHolds`.
   */
  closeAlerts(actor: StaffUser): Promise<ChannelCloseAlert[]> {
    return this.db.query<ChannelCloseAlert>(
      `WITH limits AS MATERIALIZED (
         SELECT * FROM (${THRESHOLDS}) x WHERE x.threshold IS NOT NULL
       ),
       span AS MATERIALIZED (
         SELECT blk FROM blocks_of(tstzrange(now(), now() + interval '24 hours')) AS blk
       ),
       overdue AS MATERIALIZED (
         SELECT br.room_type_id, blk AS block_start, count(*) AS n
         FROM bookings b
         JOIN booking_rooms br ON br.booking_id = b.id
         CROSS JOIN LATERAL blocks_of(br.occupied) AS blk
         WHERE b.hotel_id = $1 AND b.status = 'held' AND b.hold_expires_at <= now()
           AND br.counted_as = 'held'
         GROUP BY br.room_type_id, blk
       ),
       overstay AS MATERIALIZED (${overstayBlocksSql('br.hotel_id = $1', '$2')}),
       stock AS (
         SELECT rt.id, s.blk, GREATEST(0, LEAST(n.active,
             COALESCE(a.total_rooms, n.active)
               - COALESCE(a.booked + a.held + a.blocked, 0)
               + COALESCE(o.n, 0) - COALESCE(ov.n, 0)))::int AS rooms
         FROM room_types rt
         CROSS JOIN LATERAL (
           SELECT count(*) AS active FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active
         ) n
         CROSS JOIN span s
         LEFT JOIN room_availability a ON a.room_type_id = rt.id AND a.block_start = s.blk
         LEFT JOIN overdue o ON o.room_type_id = rt.id AND o.block_start = s.blk
         LEFT JOIN overstay ov ON ov.room_type_id = rt.id AND ov.block_start = s.blk
         WHERE rt.hotel_id = $1 AND n.active > 0
       ),
       lowest AS (
         SELECT id, min(rooms) AS rooms,
           min(blk) FILTER (WHERE rooms <= (SELECT max(threshold) FROM limits)) AS first_at
         FROM stock GROUP BY id
       )
       SELECT rt.id AS "roomTypeId", rt.code AS "roomTypeCode", rt.name AS "roomTypeName",
         l.rooms AS "roomsLeft", l.first_at AS "firstAt", c.channels
       FROM lowest l
       JOIN room_types rt ON rt.id = l.id
       CROSS JOIN LATERAL (
         SELECT json_agg(json_build_object('channelCode', m."channelCode",
             'channelName', m."channelName", 'threshold', m.threshold)
           ORDER BY lower(m."channelName"), m."channelCode") AS channels
         FROM limits m WHERE l.rooms <= m.threshold
       ) c
       WHERE c.channels IS NOT NULL
       ORDER BY rt.sort_order, rt.code`,
      [actor.hotelId, this.overstayMinutes],
    );
  }
}
