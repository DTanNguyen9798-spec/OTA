import {
  ForbiddenException,
  Injectable,
  InternalServerErrorException,
  NotFoundException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { readGuestPrivacy } from './guest-privacy.js';

/** Nút của khách sạn, kèm nút của app Khách để quầy biết vì sao đơn app vẫn bị ẩn. */
export interface HotelGuestPrivacy {
  anonymous: boolean;
  guestAppAnonymous: boolean;
}

/** Nút của quản trị app Khách. */
export interface GuestAppPrivacy {
  anonymous: boolean;
}

const hotelMissing = () => new NotFoundException('Không tìm thấy khách sạn');
const settingsMissing = () =>
  new InternalServerErrorException('Thiếu cài đặt hệ thống');

/**
 * Hai nút ẩn danh độc lập (chốt 15/12/2026). Mỗi nút chỉ đổi đúng nút của mình; cách
 * gộp hai nút nằm ở `guestDetailsVisible`. Không nhận `hotelId` từ client.
 */
@Injectable()
export class GuestPrivacyService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  async getHotel(actor: StaffUser): Promise<HotelGuestPrivacy> {
    const rows = await this.db.query<{ id: string }>(
      'SELECT id FROM hotels WHERE id = $1',
      [actor.hotelId],
    );
    if (rows.length === 0) throw hotelMissing();
    const flags = await readGuestPrivacy(this.db, actor.hotelId);
    return {
      anonymous: flags.hotelAnonymous,
      guestAppAnonymous: flags.guestAppAnonymous,
    };
  }

  /** Chủ hoặc quản lý. Chỉ ghi nhật ký khi có đổi thật, kèm giá trị cũ và mới. */
  async updateHotel(
    actor: StaffUser,
    anonymous: boolean,
  ): Promise<HotelGuestPrivacy> {
    await this.db.transaction(async (tx) => {
      // Khoá nhân viên trước mọi khoá khác, xem `lockActor`.
      if (!this.policy.manageGuestPrivacy(await lockActor(tx, actor))) {
        throw new ForbiddenException('Không có quyền bật, tắt ẩn danh khách');
      }
      const { rows } = await tx.query<{ anonymous: boolean }>(
        `SELECT guest_anonymous AS anonymous FROM hotels
         WHERE id = $1 FOR NO KEY UPDATE`,
        [actor.hotelId],
      );
      if (rows.length === 0) throw hotelMissing();
      const from = rows[0].anonymous;
      if (from === anonymous) return;
      await tx.query('UPDATE hotels SET guest_anonymous = $2 WHERE id = $1', [
        actor.hotelId,
        anonymous,
      ]);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'hotel.guest_anonymous_updated',
        target: { type: 'hotel', id: actor.hotelId },
        details: { anonymousFrom: from, anonymousTo: anonymous },
      });
    });
    return this.getHotel(actor);
  }

  async getGuestApp(): Promise<GuestAppPrivacy> {
    const [row] = await this.db.query<GuestAppPrivacy>(
      'SELECT guest_app_anonymous AS anonymous FROM platform_settings WHERE id',
    );
    if (!row) throw settingsMissing();
    return row;
  }

  /** Chỉ quản trị toàn hệ thống. Ghi nhật ký hệ thống khi có đổi thật. */
  updateGuestApp(
    admin: PlatformAdmin,
    anonymous: boolean,
  ): Promise<GuestAppPrivacy> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, admin);
      const { rows } = await tx.query<GuestAppPrivacy>(
        `SELECT guest_app_anonymous AS anonymous FROM platform_settings
         WHERE id FOR UPDATE`,
      );
      if (rows.length === 0) throw settingsMissing();
      const from = rows[0].anonymous;
      if (from === anonymous) return { anonymous };
      await tx.query(
        'UPDATE platform_settings SET guest_app_anonymous = $1 WHERE id',
        [anonymous],
      );
      await this.platformAudit.record(tx, {
        actorId: admin.id,
        action: 'guest_app.anonymous_updated',
        details: { anonymousFrom: from, anonymousTo: anonymous },
      });
      return { anonymous };
    });
  }
}
