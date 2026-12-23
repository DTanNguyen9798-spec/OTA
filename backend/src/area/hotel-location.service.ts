import { Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import type { HotelLocation } from './hotel-location.schemas.js';

export interface HotelLocationView {
  code: string;
  name: string;
  /** `null` = chưa gán khu vực: app Khách chưa hiện khách sạn này. */
  areaName: string | null;
  lat: number | null;
  lng: number | null;
}

/**
 * Toạ độ khách sạn (`hotels.lat/lng`): app Khách tính khoảng cách từ tâm khu vực tới đây.
 * Chỉ quản trị toàn hệ thống sửa, ghi `platform_audit_log`.
 */
@Injectable()
export class HotelLocationService {
  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  list(): Promise<HotelLocationView[]> {
    return this.db.query<HotelLocationView>(
      `SELECT h.code, h.name, a.name AS "areaName", h.lat, h.lng
       FROM hotels h LEFT JOIN areas a ON a.id = h.area_id
       WHERE h.code IS NOT NULL ORDER BY lower(h.name), h.code`,
    );
  }

  /** Không đổi gì thì không ghi nhật ký. */
  update(
    actor: PlatformAdmin,
    code: string,
    input: HotelLocation,
  ): Promise<HotelLocationView> {
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<HotelLocationView & { id: string }>(
        `SELECT h.id, h.code, h.name, h.lat, h.lng,
           (SELECT a.name FROM areas a WHERE a.id = h.area_id) AS "areaName"
         FROM hotels h WHERE h.code = $1 FOR NO KEY UPDATE`,
        [code],
      );
      if (rows.length === 0) {
        throw new NotFoundException('Không tìm thấy khách sạn');
      }
      const { id, ...before } = rows[0];
      if (before.lat === input.lat && before.lng === input.lng) return before;
      await tx.query('UPDATE hotels SET lat = $2, lng = $3 WHERE id = $1', [
        id,
        input.lat,
        input.lng,
      ]);
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'hotel.location_updated',
        target: { type: 'hotel', id },
        details: {
          latFrom: before.lat,
          latTo: input.lat,
          lngFrom: before.lng,
          lngTo: input.lng,
        },
      });
      return { ...before, ...input };
    });
  }
}
