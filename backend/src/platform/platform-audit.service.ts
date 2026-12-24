import { Injectable } from '@nestjs/common';
import pg from 'pg';

export type PlatformAuditAction =
  | 'platform_admin.granted'
  | 'platform_admin.revoked'
  | 'platform_admin.logged_out'
  | 'area.created'
  | 'area.updated'
  | 'area.deleted'
  | 'hotel.created'
  | 'hotel.location_updated'
  | 'channel.created'
  | 'channel.updated'
  | 'channel_terms.created'
  | 'channel_room_map.created'
  | 'channel_room_map.updated'
  | 'channel_room_map.deleted'
  | 'channel_sender.created'
  | 'channel_sender.updated'
  | 'inbound_email.handled'
  | 'guest_app.anonymous_updated'
  | 'guest_device.no_show_reset';

export interface PlatformAuditEntry {
  /** null khi chạy lệnh trên máy chủ. */
  actorId: string | null;
  action: PlatformAuditAction;
  target?: { type: string; id: string };
  /** Không đưa token, tên, điện thoại hay giấy tờ khách vào đây. */
  details?: Record<string, string | number | boolean | null>;
}

/** Nhật ký thao tác trên dữ liệu chung, bảng `platform_audit_log` (không theo khách sạn). */
@Injectable()
export class PlatformAuditService {
  /** Ghi trong cùng transaction với thao tác: có thao tác thì chắc chắn có nhật ký. */
  async record(tx: pg.ClientBase, entry: PlatformAuditEntry): Promise<void> {
    await tx.query(
      `INSERT INTO platform_audit_log (actor_id, action, target_type, target_id, details)
       VALUES ($1, $2, $3, $4, $5)`,
      [
        entry.actorId,
        entry.action,
        entry.target?.type ?? null,
        entry.target?.id ?? null,
        JSON.stringify(entry.details ?? {}),
      ],
    );
  }
}
