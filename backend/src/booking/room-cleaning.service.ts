import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';

/**
 * Dọn gấp (câu 103: A): phút dọn sau lúc trả thật không giữ đủ, VÀ có người thật cần phòng
 * trong phút dọn đó. `alias` là tên của `booking_rooms` trong câu lệnh; cùng cách tính ở trả
 * phòng, sơ đồ phòng và nút "Đã dọn xong".
 *
 * Người thật cần phòng: có lượt khác ở chính phòng này, hoặc hạng kín (các phòng còn lại không
 * đủ cho số lượt và khách quá giờ). Lượt `reserved` đã qua hết giờ hẹn mà quầy chưa chốt thì
 * không tính: không ai tới nữa. Lượt đó vẫn vướng ràng buộc chống trùng nên phòng vẫn mất phút
 * dọn; tính theo hiện tại nên có khách mới xếp vào giờ dọn thì lúc đó báo.
 *
 * Cùng phòng chỉ tính lượt đang chờ hoặc đang ở: lượt `checked_out` thì khách đã đi, không cần
 * phòng nữa ("Khách đã ở xong" chốt lượt cũ thẳng sang `checked_out` mà không tạo nhắc dọn mới).
 * Hạng kín vẫn tính lượt đã trả ở phòng khác, vì phút dọn của nó chiếm phòng đó thật.
 *
 * Chỉ đọc để nhắc, không quyết định bán phòng. Dọn 0 phút thì không bao giờ dọn gấp.
 */
export const rushSql = (alias: string) => {
  const cleanUntil = `${alias}.checked_out_at + make_interval(mins => ${alias}.cleaning_minutes)`;
  const cleaning = `tstzrange(${alias}.checked_out_at, ${cleanUntil})`;
  const alive = `o.id <> ${alias}.id AND o.counted_as IS NOT NULL
    AND NOT (o.status = 'reserved' AND o.ends_at <= clock_timestamp())`;
  const touchesBlock = `o.occupied && tstzrange(blk, blk + interval '30 minutes')`;
  // Cận `starts_at` chỉ để dùng index (hotel_id, starts_at), rộng hơn mọi lượt có thể khớp:
  // lượt dài tối đa 366 ngày + phút dọn tối đa 1 ngày, nhận phòng sớm tối đa 1 ngày (CHECK của
  // `booking_rooms`), cộng 1 ngày dư. Chỉ bỏ sót khách bị quên trả phòng hơn một năm.
  const nearby = `o.starts_at > ${alias}.checked_out_at - interval '368 days'
          AND o.starts_at < ${cleanUntil} + interval '2 days'`;
  // CASE: chỉ chạy các truy vấn con khi phút dọn thật sự thiếu (hiếm).
  return `(CASE WHEN ${alias}.status = 'checked_out' AND ${alias}.cleaning_minutes > 0
      AND upper(${alias}.occupied) < ${cleanUntil}
    THEN EXISTS (
      SELECT 1 FROM booking_rooms o
      WHERE o.room_id = ${alias}.room_id AND ${alive}
        AND o.status IN ('reserved', 'checked_in') AND o.occupied && ${cleaning}
    ) OR EXISTS (
      SELECT 1 FROM rooms own
      CROSS JOIN LATERAL blocks_of(${cleaning}) AS blk
      JOIN room_availability av
        ON av.room_type_id = own.room_type_id AND av.block_start = blk
      WHERE own.id = ${alias}.room_id AND av.total_rooms - av.blocked <= (
        -- Mỗi phòng một lần; khách quá giờ đếm riêng với lượt sau đã xếp vào phòng đó, như
        -- overstayBlocksSql.
        SELECT count(DISTINCT (COALESCE(o.room_id, o.id), ${touchesBlock}))
        FROM booking_rooms o LEFT JOIN rooms r ON r.id = o.room_id
        WHERE o.hotel_id = ${alias}.hotel_id AND ${nearby} AND ${alive}
          AND COALESCE(r.room_type_id, o.room_type_id) = own.room_type_id
          AND o.room_id IS DISTINCT FROM ${alias}.room_id
          AND (${touchesBlock}
            -- Khách quá giờ còn trong phòng tới giờ, nhưng chỉ từ lúc nhận phòng.
            OR (o.status = 'checked_in' AND o.ends_at <= clock_timestamp()
              AND o.checked_in_at < ${cleanUntil}))
      )
    )
    ELSE false END)`;
};

export interface RoomCleaningState {
  roomId: string;
  /** Lượt trả gần nhất của phòng. */
  bookingRoomId: string;
  vacatedAt: Date;
  rush: boolean;
  /** null: chưa dọn. */
  cleanedAt: Date | null;
  cleanedBy: { id: string; displayName: string } | null;
}

interface StateRow extends Omit<RoomCleaningState, 'cleanedBy'> {
  cleanedById: string | null;
  cleanedByName: string | null;
}

/**
 * "Đã dọn xong" (câu 101: A, docs/nghiep-vu-khach-san.md mục 8). Chỉ là lời nhắc: không đụng
 * `booking_rooms`, tồn phòng hay outbox, nên không thể làm đặt trùng hay sai đối soát. Dòng
 * `room_cleaning` do trigger ghi lúc trả phòng.
 *
 * Bấm lại, hai máy cùng bấm: lệnh UPDATE chỉ ăn khi còn chưa dọn và đúng lượt đã thấy trên màn
 * hình; bên sau thấy đã dọn thì trả về trạng thái đang có, không ghi nhật ký lần hai. Màn hình
 * cũ (lượt trả trước) thì báo 409, không xoá "Chưa dọn" của lượt trả sau.
 */
@Injectable()
export class RoomCleaningService {
  private readonly policy = new StaffPolicy();
  private readonly listeners: ((hotelId: string) => void)[] = [];

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  /** Báo sau khi đã ghi (sau commit), để các quầy khác tải lại sơ đồ phòng. */
  onCleaned(listener: (hotelId: string) => void): void {
    this.listeners.push(listener);
  }

  async markCleaned(
    actor: StaffUser,
    roomId: string,
    bookingRoomId: string,
  ): Promise<RoomCleaningState> {
    const { state, changed } = await this.db.transaction(async (tx) => {
      // Khoá đầu tiên: người vừa bị khoá, hạ quyền không bấm nốt được.
      if (!this.policy.markRoomsCleaned(await lockActor(tx, actor))) {
        throw new ForbiddenException('Không có quyền báo dọn phòng xong');
      }
      const { rowCount: known } = await tx.query(
        'SELECT 1 FROM rooms WHERE id = $1 AND hotel_id = $2',
        [roomId, actor.hotelId],
      );
      if (!known) throw new NotFoundException('Không tìm thấy phòng');
      const { rowCount } = await tx.query(
        `UPDATE room_cleaning
         SET cleaned_at = clock_timestamp(), cleaned_by = $3
         WHERE room_id = $1 AND hotel_id = $2 AND booking_room_id = $4
           AND cleaned_at IS NULL`,
        [roomId, actor.hotelId, actor.id, bookingRoomId],
      );
      // Đọc sau UPDATE: bên bấm trước đã commit thì thấy được ở đây.
      const { rows } = await tx.query<StateRow>(
        `SELECT rc.room_id AS "roomId", rc.booking_room_id AS "bookingRoomId",
           rc.vacated_at AS "vacatedAt", ${rushSql('br')} AS rush,
           rc.cleaned_at AS "cleanedAt", s.id AS "cleanedById",
           s.display_name AS "cleanedByName"
         FROM room_cleaning rc
         JOIN booking_rooms br ON br.id = rc.booking_room_id
         LEFT JOIN staff s ON s.id = rc.cleaned_by
         WHERE rc.room_id = $1 AND rc.hotel_id = $2`,
        [roomId, actor.hotelId],
      );
      const row = rows[0];
      if (!row || row.bookingRoomId !== bookingRoomId) {
        throw new ConflictException(
          'Phòng này vừa có lượt trả khác hoặc không có lượt chờ dọn, hãy tải lại',
        );
      }
      if (rowCount) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room.cleaned',
          target: { type: 'room', id: roomId },
          details: {
            bookingRoomId,
            vacatedAt: row.vacatedAt.toISOString(),
            rush: row.rush,
          },
        });
      }
      return { state: toState(row), changed: Boolean(rowCount) };
    });
    if (changed) {
      for (const listener of this.listeners) {
        // Báo quầy khác hỏng thì quầy đó vẫn tải lại theo nhịp; không làm hỏng lần bấm.
        try {
          listener(actor.hotelId);
        } catch {
          // bỏ qua
        }
      }
    }
    return state;
  }
}

function toState({
  cleanedById,
  cleanedByName,
  ...row
}: StateRow): RoomCleaningState {
  return {
    ...row,
    cleanedBy:
      cleanedById === null
        ? null
        : { id: cleanedById, displayName: cleanedByName ?? '' },
  };
}
