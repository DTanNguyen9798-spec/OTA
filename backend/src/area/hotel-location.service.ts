import { Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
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
  address: string | null;
  /** Số công khai của khách sạn, chỉ gồm chữ số. */
  phone: string | null;
}

/**
 * Vị trí và số điện thoại khách sạn (`hotels.lat/lng/address/phone`): app Khách tính khoảng
 * cách từ tâm khu vực tới toạ độ, hiện địa chỉ, mở chỉ đường và nút Gọi.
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
      `SELECT h.code, h.name, a.name AS "areaName", h.lat, h.lng, h.address, h.phone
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
      await lockPlatformActor(tx, actor);
      const { rows } = await tx.query<HotelLocationView & { id: string }>(
        `SELECT h.id, h.code, h.name, h.lat, h.lng, h.address, h.phone,
           (SELECT a.name FROM areas a WHERE a.id = h.area_id) AS "areaName"
         FROM hotels h WHERE h.code = $1 FOR NO KEY UPDATE`,
        [code],
      );
      if (rows.length === 0) {
        throw new NotFoundException('Không tìm thấy khách sạn');
      }
      const { id, ...before } = rows[0];
      const after = {
        lat: input.lat === undefined ? before.lat : input.lat,
        lng: input.lng === undefined ? before.lng : input.lng,
        address: input.address === undefined ? before.address : input.address,
        phone: input.phone === undefined ? before.phone : input.phone,
      };
      const moved = before.lat !== after.lat || before.lng !== after.lng;
      const renamed = before.address !== after.address;
      const rephoned = before.phone !== after.phone;
      if (!moved && !renamed && !rephoned) return before;
      await tx.query(
        'UPDATE hotels SET lat = $2, lng = $3, address = $4, phone = $5 WHERE id = $1',
        [id, after.lat, after.lng, after.address, after.phone],
      );
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'hotel.location_updated',
        target: { type: 'hotel', id },
        details: {
          latFrom: before.lat,
          latTo: after.lat,
          lngFrom: before.lng,
          lngTo: after.lng,
          ...(renamed && {
            addressFrom: before.address,
            addressTo: after.address,
          }),
          ...(rephoned && {
            phoneFrom: before.phone,
            phoneTo: after.phone,
          }),
        },
      });
      return { ...before, ...after };
    });
  }
}
