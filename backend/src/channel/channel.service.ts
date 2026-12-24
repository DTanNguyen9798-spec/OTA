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
import type { CreateChannel, UpdateChannel } from './channel.schemas.js';

export interface ChannelAdminView {
  code: string;
  name: string;
  hasExternalCode: boolean;
  /** Kênh nhắn tin, đối soát như Zalo, Facebook. Chỉ đặt lúc tạo. */
  isMessaging: boolean;
  isActive: boolean;
  /** Kênh code dùng cố định (app Khách, tại quầy): không tắt được. */
  system: boolean;
}

/** Kênh cho quầy lễ tân: chỉ kênh đang bật, không có cờ quản trị. */
export interface DeskChannelView {
  code: string;
  name: string;
  hasExternalCode: boolean;
  /** Kênh nhắn tin: khách trả thẳng khách sạn, chưa thu thì đơn không hoàn tiền không tính. */
  isMessaging: boolean;
  /** Khách sạn này được đánh dấu đơn không hoàn tiền của kênh (Chủ cài, câu 52). */
  nonRefundableAllowed: boolean;
}

// Kênh hệ thống: trùng danh sách trong trigger `channels_guard`.
const VIEW = `code, name, has_external_code AS "hasExternalCode",
  is_messaging AS "isMessaging", is_active AS "isActive", code IN ('direct', 'walk_in') AS system`;

const channelMissing = () => new NotFoundException('Không tìm thấy kênh');

const conflict = (message: string, errorCode: string, cause: unknown) =>
  new ConflictException({ statusCode: 409, message, errorCode }, { cause });

/** Ràng buộc trong database (migration quan-tri-kenh) -> thông báo cho người dùng. */
async function translate<T>(work: () => Promise<T>): Promise<T> {
  try {
    return await work();
  } catch (error) {
    if (!(error instanceof pg.DatabaseError)) throw error;
    switch (error.constraint) {
      case 'channels_pkey':
        throw conflict(
          'Mã kênh đã có, hãy chọn mã khác',
          'channel_code_taken',
          error,
        );
      case 'channels_name_key':
        throw conflict(
          'Tên kênh đã có, hãy chọn tên khác',
          'channel_name_taken',
          error,
        );
      case 'channels_system_active':
        throw conflict(
          'Kênh app Khách và kênh tại quầy luôn phải bật',
          'channel_required',
          error,
        );
      default:
        throw error;
    }
  }
}

/**
 * Kênh bán là dữ liệu chung của cả hệ thống: thêm, đổi tên, bật/tắt do quản trị hệ thống
 * làm, ghi vào `platform_audit_log`. Không xoá. Không đổi mã kênh, "có mã đơn" hay "kênh nhắn tin".
 * Tắt kênh chỉ chặn booking mới; booking đã có vẫn chạy bình thường.
 */
@Injectable()
export class ChannelService {
  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  /** Kênh đang bật trước, rồi theo tên. */
  list(): Promise<ChannelAdminView[]> {
    return this.db.query<ChannelAdminView>(
      `SELECT ${VIEW} FROM channels ORDER BY is_active DESC, lower(name), code`,
    );
  }

  /**
   * Kênh đang bật cho quầy, theo tên. Kênh đã tắt không có ở đây; đơn cũ của kênh đó
   * vẫn mang tên kênh trong `GET /bookings` (JOIN thẳng bảng `channels`).
   */
  listActive(hotelId: string): Promise<DeskChannelView[]> {
    return this.db.query<DeskChannelView>(
      `SELECT code, name, has_external_code AS "hasExternalCode",
         is_messaging AS "isMessaging",
         non_refundable_allowed($1, code) AS "nonRefundableAllowed"
       FROM channels WHERE is_active ORDER BY lower(name), code`,
      [hotelId],
    );
  }

  create(
    actor: PlatformAdmin,
    input: CreateChannel,
  ): Promise<ChannelAdminView> {
    return translate(() =>
      this.db.transaction(async (tx) => {
        await lockPlatformActor(tx, actor);
        const { rows } = await tx.query<ChannelAdminView>(
          `INSERT INTO channels (code, name, has_external_code, is_messaging)
           VALUES ($1, $2, $3, $4) RETURNING ${VIEW}`,
          [input.code, input.name, input.hasExternalCode, input.isMessaging],
        );
        const channel = rows[0];
        await this.platformAudit.record(tx, {
          actorId: actor.id,
          action: 'channel.created',
          target: { type: 'channel', id: channel.code },
          details: {
            name: channel.name,
            hasExternalCode: channel.hasExternalCode,
            isMessaging: channel.isMessaging,
          },
        });
        return channel;
      }),
    );
  }

  /** Chỉ ghi nhật ký khi có giá trị đổi thật, kèm giá trị cũ và mới. */
  update(
    actor: PlatformAdmin,
    code: string,
    input: UpdateChannel,
  ): Promise<ChannelAdminView> {
    return translate(() =>
      this.db.transaction(async (tx) => {
        await lockPlatformActor(tx, actor);
        const { rows: before } = await tx.query<ChannelAdminView>(
          `SELECT ${VIEW} FROM channels WHERE code = $1 FOR NO KEY UPDATE`,
          [code],
        );
        if (before.length === 0) throw channelMissing();
        const { rows } = await tx.query<ChannelAdminView>(
          `UPDATE channels SET name = COALESCE($2, name),
             is_active = COALESCE($3, is_active)
           WHERE code = $1 RETURNING ${VIEW}`,
          [code, input.name ?? null, input.isActive ?? null],
        );
        const old = before[0];
        const updated = rows[0];
        const details: Record<string, string | boolean> = {};
        for (const key of ['name', 'isActive'] as const) {
          if (old[key] !== updated[key]) {
            details[`${key}From`] = old[key];
            details[`${key}To`] = updated[key];
          }
        }
        if (Object.keys(details).length > 0) {
          await this.platformAudit.record(tx, {
            actorId: actor.id,
            action: 'channel.updated',
            target: { type: 'channel', id: code },
            details,
          });
        }
        return updated;
      }),
    );
  }
}
