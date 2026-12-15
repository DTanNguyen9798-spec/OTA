import { Injectable, NotFoundException } from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { CleaningSettings, UpdateCleaning } from './cleaning.js';

const hotelMissing = () => new NotFoundException('Không tìm thấy khách sạn');

/**
 * Phút dọn phòng của khách sạn người đăng nhập. Không nhận `hotelId` từ client.
 *
 * Mỗi lượt ở chụp lại phút dọn lúc được thêm (`booking_rooms.cleaning_minutes`), nên đổi
 * ở đây không làm dịch khoảng chiếm phòng hay tồn phòng của lượt đã có, kể cả khi lượt đó
 * được dời giờ ra, nhận hoặc trả phòng sau này. Lượt thêm mới (kể cả lượt mở ra khi chuyển
 * phòng) và kết quả tra phòng trống dùng giá trị mới.
 */
@Injectable()
export class CleaningService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  async get(actor: StaffUser): Promise<CleaningSettings> {
    const [row] = await this.db.query<CleaningSettings>(
      `SELECT cleaning_minutes AS "cleaningMinutes" FROM hotels WHERE id = $1`,
      [actor.hotelId],
    );
    if (!row) throw hotelMissing();
    return row;
  }

  /** Chỉ ghi nhật ký khi có đổi thật, kèm giá trị cũ và mới. */
  update(actor: StaffUser, input: UpdateCleaning): Promise<CleaningSettings> {
    return this.db.transaction(async (tx) => {
      const { rows: before } = await tx.query<CleaningSettings>(
        `SELECT cleaning_minutes AS "cleaningMinutes" FROM hotels
         WHERE id = $1 FOR NO KEY UPDATE`,
        [actor.hotelId],
      );
      if (before.length === 0) throw hotelMissing();
      const from = before[0].cleaningMinutes;
      const to = input.cleaningMinutes;
      if (from === to) return { cleaningMinutes: from };
      await tx.query('UPDATE hotels SET cleaning_minutes = $2 WHERE id = $1', [
        actor.hotelId,
        to,
      ]);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.cleaning_minutes_updated',
        target: { type: 'hotel', id: actor.hotelId },
        details: { cleaningMinutesFrom: from, cleaningMinutesTo: to },
      });
      return { cleaningMinutes: to };
    });
  }
}
