import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import type { RoomRate } from '../booking/room-rate.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type PutRoomRate,
  RATE_KEYS,
  RATE_SELECT,
  type RoomTypeRate,
} from './room-rates.js';

const roomTypeMissing = () =>
  new NotFoundException('Không tìm thấy hạng phòng');

const priceChanged = () =>
  new ConflictException({
    statusCode: 409,
    message:
      'Giá hạng phòng vừa được sửa từ nơi khác. Xem giá mới rồi nhập lại',
    errorCode: 'price_changed',
  });

const SELECT = `SELECT rt.id AS "roomTypeId", rt.code, rt.name, rt.description,
    rt.amenities, ${RATE_SELECT} AS rate
  FROM room_types rt LEFT JOIN room_type_rates rr ON rr.room_type_id = rt.id`;

/**
 * Khoá dòng hạng phòng rồi mới đọc giá bằng câu riêng. Gộp một câu thì ở READ COMMITTED,
 * chờ khoá xong vẫn thấy giá cũ (snapshot lấy trước khi chờ), nên người sau đè người trước.
 */
async function lockAndRead(
  tx: pg.PoolClient,
  hotelId: string,
  roomTypeId: string,
): Promise<RoomTypeRate> {
  const params = [roomTypeId, hotelId];
  const { rowCount } = await tx.query(
    `SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
    params,
  );
  if (!rowCount) throw roomTypeMissing();
  const { rows } = await tx.query<RoomTypeRate>(
    `${SELECT} WHERE rt.id = $1 AND rt.hotel_id = $2`,
    params,
  );
  return rows[0];
}

/**
 * Bảng giá thường theo hạng phòng của khách sạn người đăng nhập. Không nhận `hotelId` từ
 * client; hạng của khách sạn khác trả 404.
 *
 * Giá ở đây là giá app Khách hiện (`room-rate.ts`). Giá được chụp vào
 * `bookings.quoted_price_vnd` lúc giữ chỗ, nên đổi hoặc xoá giá không ảnh hưởng đơn đã có.
 */
@Injectable()
export class RoomRatesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageRoomRates(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa bảng giá');
    }
  }

  list(actor: StaffUser): Promise<RoomTypeRate[]> {
    return this.db.query<RoomTypeRate>(
      `${SELECT} WHERE rt.hotel_id = $1 ORDER BY rt.sort_order, rt.code`,
      [actor.hotelId],
    );
  }

  /** Thêm hoặc thay giá của một hạng. Chỉ ghi nhật ký khi có đổi thật, kèm cũ và mới. */
  put(
    actor: StaffUser,
    roomTypeId: string,
    input: PutRoomRate,
  ): Promise<RoomTypeRate> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const before = await lockAndRead(tx, actor.hotelId, roomTypeId);
      const old = before.rate;
      const changed = RATE_KEYS.filter((k) => old?.[k] !== input[k]);
      // Giống giá muốn lưu thì coi như xong, để gửi lại sau lỗi mạng không bị 409.
      if (changed.length === 0) return before;
      const { expected, ...next } = input;
      if (
        expected !== undefined &&
        (expected === null || old === null
          ? expected !== old
          : RATE_KEYS.some((k) => old[k] !== expected[k]))
      ) {
        throw priceChanged();
      }

      await tx.query(
        `INSERT INTO room_type_rates (room_type_id, hotel_id, hour_first_hours,
           hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (room_type_id) DO UPDATE SET
           hour_first_hours = EXCLUDED.hour_first_hours,
           hour_first_vnd = EXCLUDED.hour_first_vnd,
           hour_extra_vnd = EXCLUDED.hour_extra_vnd,
           night_vnd = EXCLUDED.night_vnd,
           day_vnd = EXCLUDED.day_vnd`,
        [
          roomTypeId,
          actor.hotelId,
          input.hourFirstHours,
          input.hourFirstVnd,
          input.hourExtraVnd,
          input.nightVnd,
          input.dayVnd,
        ],
      );
      const details: Record<string, number | null> = {};
      for (const key of changed) {
        details[`${key}From`] = old?.[key] ?? null;
        details[`${key}To`] = input[key];
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.room_rate_updated',
        target: { type: 'room_type', id: roomTypeId },
        details,
      });
      const rate: RoomRate = next;
      return { ...before, rate };
    });
  }

  /**
   * Xoá giá của một hạng, đưa hạng về "chưa có giá". Hạng vốn chưa có giá thì không đổi,
   * không ghi nhật ký. Đơn đã có và chỗ đang giữ không đổi vì giá đã chụp vào `bookings.quoted_price_vnd` lúc giữ chỗ.
   */
  remove(
    actor: StaffUser,
    roomTypeId: string,
    expected?: string,
  ): Promise<RoomTypeRate> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const before = await lockAndRead(tx, actor.hotelId, roomTypeId);
      const old = before.rate;
      if (old === null) return before;
      if (
        expected !== undefined &&
        expected !== RATE_KEYS.map((k) => old[k]).join(',')
      ) {
        throw priceChanged();
      }

      await tx.query(
        `DELETE FROM room_type_rates WHERE room_type_id = $1 AND hotel_id = $2`,
        [roomTypeId, actor.hotelId],
      );
      const details: Record<string, number | null> = {};
      for (const key of RATE_KEYS) {
        details[`${key}From`] = old[key];
        details[`${key}To`] = null;
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.room_rate_deleted',
        target: { type: 'room_type', id: roomTypeId },
        details,
      });
      return { ...before, rate: null };
    });
  }
}
