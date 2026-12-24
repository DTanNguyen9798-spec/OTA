import { ConflictException, Injectable } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import { PlatformAuditService } from './platform-audit.service.js';
import type { CreateHotel } from './platform.schemas.js';

/** Chỉ lệnh chạy trên máy chủ gọi tới (`npm run hotel:create`), không có API. */
@Injectable()
export class HotelProvisionService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: PlatformAuditService,
  ) {}

  /**
   * Chỉ tạo khách sạn, không tạo tài khoản, phòng hay giá. Mã đã có thì báo lỗi, không ghi
   * đè; ràng buộc UNIQUE quyết định nên hai lệnh chạy cùng lúc cũng chỉ tạo được một.
   */
  create(input: CreateHotel): Promise<{ id: string }> {
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO hotels (code, name) VALUES ($1, $2)
         ON CONFLICT ON CONSTRAINT hotels_code_key DO NOTHING
         RETURNING id`,
        [input.code, input.name],
      );
      const hotel = rows[0];
      if (!hotel) {
        throw new ConflictException('Mã khách sạn này đã có, không tạo gì');
      }
      await this.audit.record(tx, {
        actorId: null,
        action: 'hotel.created',
        target: { type: 'hotel', id: hotel.id },
        details: {
          source: 'server_command',
          code: input.code,
          name: input.name,
        },
      });
      return { id: hotel.id };
    });
  }
}
