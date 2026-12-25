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
 * Phút dọn sau lúc trả thật không giữ đủ (vướng lượt kế tiếp hoặc hết hạng lúc trả muộn, câu
 * 103: A): phòng đã bán lại được trước khi dọn xong, quầy phải dọn gấp. `alias` là tên của
 * `booking_rooms` trong câu lệnh; cùng cách tính ở trả phòng, sơ đồ phòng và nút "Đã dọn xong".
 * Dọn 0 phút thì không có phút dọn nào để thiếu: không bao giờ dọn gấp (trả muộn khi đó vẫn
 * nhả phòng từ giờ ra hẹn, như trước câu 103).
 */
export const rushSql = (alias: string) => `(${alias}.status = 'checked_out'
  AND ${alias}.cleaning_minutes > 0
  AND upper(${alias}.occupied)
    < ${alias}.checked_out_at + make_interval(mins => ${alias}.cleaning_minutes))`;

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
