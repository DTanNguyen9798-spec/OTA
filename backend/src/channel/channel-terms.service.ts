import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import type { CreateChannelTerms } from './channel-terms.schemas.js';

export interface ChannelTermsView {
  channelCode: string;
  channelName: string;
  effectiveFrom: string;
  commissionBps: number | null;
  serviceFeeVnd: number | null;
  settlementCycle: 'semi_monthly' | 'monthly' | null;
  freeCancelMinutes: number | null;
  /** Dòng đang áp dụng hôm nay (theo giờ khách sạn) của kênh đó. */
  current: boolean;
}

export interface HotelChannelTerms {
  hotelCode: string;
  hotelName: string;
  /** Hôm nay theo múi giờ khách sạn. Dòng mới phải có ngày hiệu lực sau ngày này. */
  today: string;
  terms: ChannelTermsView[];
}

interface HotelRow {
  id: string;
  name: string;
  today: string;
}

// Ngày trả dạng chuỗi: kiểu `date` của pg thành Date theo múi giờ máy chủ, dễ lệch ngày.
// Phí là bigint (pg trả chuỗi); trong khoảng số nguyên an toàn của JavaScript.
const columns = (today: string) => `t.channel_code AS "channelCode",
  c.name AS "channelName",
  to_char(t.effective_from, 'YYYY-MM-DD') AS "effectiveFrom",
  t.commission_bps AS "commissionBps",
  t.service_fee_vnd::float8 AS "serviceFeeVnd",
  t.settlement_cycle AS "settlementCycle",
  t.free_cancel_minutes AS "freeCancelMinutes",
  COALESCE(t.effective_from = max(t.effective_from)
    FILTER (WHERE t.effective_from <= ${today}::date)
    OVER (PARTITION BY t.channel_code), false) AS current`;

const conflict = (message: string, errorCode: string, cause?: unknown) =>
  new ConflictException({ statusCode: 409, message, errorCode }, { cause });

/**
 * Điều khoản kênh (`channel_terms`): hoa hồng, phí, kỳ đối soát, hạn huỷ theo khách sạn,
 * kênh và ngày hiệu lực. Chỉ quản trị toàn hệ thống thêm, ghi `platform_audit_log`.
 *
 * View `booking_settlement` chọn điều khoản theo **ngày ra** của từng booking
 * (`effective_from <= settle_on`), booking chụp hạn huỷ lúc tạo. Nên chỉ cho **thêm dòng
 * có hiệu lực từ ngày mai** trở đi, không sửa, không xoá: booking đã ra (kỳ cũ) luôn giữ
 * nguyên số tiền.
 */
@Injectable()
export class ChannelTermsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  /** Mọi dòng của khách sạn, theo kênh rồi ngày hiệu lực mới nhất trước. */
  list(hotelCode: string): Promise<HotelChannelTerms> {
    return this.db.transaction(async (tx) => {
      const hotel = await this.hotel(tx, hotelCode);
      const { rows } = await tx.query<ChannelTermsView>(
        `SELECT ${columns('$2')}
         FROM channel_terms t JOIN channels c ON c.code = t.channel_code
         WHERE t.hotel_id = $1
         ORDER BY lower(c.name), t.channel_code, t.effective_from DESC`,
        [hotel.id, hotel.today],
      );
      return {
        hotelCode,
        hotelName: hotel.name,
        today: hotel.today,
        terms: rows,
      };
    });
  }

  create(
    actor: PlatformAdmin,
    hotelCode: string,
    input: CreateChannelTerms,
  ): Promise<ChannelTermsView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const hotel = await this.hotel(tx, hotelCode);
      // Cùng `now()` của transaction với lúc ghi: không lọt qua nửa đêm.
      if (input.effectiveFrom <= hotel.today) {
        throw conflict(
          'Điều khoản mới chỉ áp dụng từ ngày mai trở đi, để booking đã ra không đổi số tiền',
          'terms_not_future',
        );
      }
      try {
        await tx.query(
          `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
             service_fee_vnd, settlement_cycle, free_cancel_minutes)
           VALUES ($1, $2, $3, $4, $5, $6, $7)`,
          [
            hotel.id,
            input.channelCode,
            input.effectiveFrom,
            input.commissionBps,
            input.serviceFeeVnd,
            input.settlementCycle,
            input.freeCancelMinutes,
          ],
        );
      } catch (error) {
        if (!(error instanceof pg.DatabaseError)) throw error;
        if (error.constraint === 'channel_terms_pkey') {
          throw conflict(
            'Kênh này đã có điều khoản từ ngày đó, hãy chọn ngày khác',
            'terms_date_taken',
            error,
          );
        }
        if (error.constraint === 'channel_terms_channel_code_fkey') {
          throw new NotFoundException('Không tìm thấy kênh');
        }
        throw error;
      }
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_terms.created',
        target: { type: 'hotel', id: hotel.id },
        details: { ...input },
      });
      // `current` cần mọi dòng của kênh, nên lọc đúng dòng vừa thêm ở ngoài.
      const { rows } = await tx.query<ChannelTermsView>(
        `SELECT * FROM (
           SELECT ${columns('$3')}
           FROM channel_terms t JOIN channels c ON c.code = t.channel_code
           WHERE t.hotel_id = $1 AND t.channel_code = $2
         ) x WHERE "effectiveFrom" = $4`,
        [hotel.id, input.channelCode, hotel.today, input.effectiveFrom],
      );
      return rows[0];
    });
  }

  private async hotel(tx: pg.ClientBase, code: string) {
    const { rows } = await tx.query<HotelRow>(
      `SELECT id, name,
         to_char((now() AT TIME ZONE timezone)::date, 'YYYY-MM-DD') AS today
       FROM hotels WHERE code = $1`,
      [code],
    );
    if (rows.length === 0) {
      throw new NotFoundException('Không tìm thấy khách sạn');
    }
    return rows[0];
  }
}
