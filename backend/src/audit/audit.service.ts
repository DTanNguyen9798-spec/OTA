import { Injectable } from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';

export type AuditAction =
  | 'auth.login'
  | 'auth.login_failed'
  | 'auth.locked'
  | 'auth.logout'
  | 'auth.password_changed'
  | 'auth.password_change_failed'
  | 'staff.created'
  | 'staff.updated'
  | 'staff.password_reset'
  | 'staff.sessions_revoked'
  | 'staff.permission_granted'
  | 'staff.permission_revoked'
  | 'hotel.booking_rules_updated'
  | 'hotel.cleaning_minutes_updated'
  | 'hotel.room_rate_updated'
  | 'hotel.room_rate_deleted'
  | 'hotel.rate_rule_created'
  | 'hotel.rate_rule_updated'
  | 'hotel.rate_rule_deleted'
  | 'hotel.area_assigned'
  | 'hotel.area_unassigned'
  | 'hotel.guest_anonymous_updated'
  | 'hotel.alert_settings_updated'
  | 'hotel.non_refundable_channel_updated'
  | 'hotel.channel_threshold_updated'
  | 'room_type.created'
  | 'room_type.updated'
  | 'room.created'
  | 'room.activated'
  | 'room.deactivated'
  | 'room.code_updated'
  | 'room.type_changed'
  | 'room.locked'
  | 'room.unlocked'
  | 'room.cleaned'
  | 'room_type.sale_cap_set'
  | 'booking.held'
  | 'booking.confirmed'
  | 'booking.cancelled'
  | 'booking.acknowledged'
  | 'booking.guest_moved'
  | 'booking.walk_in'
  | 'booking.room_assigned'
  | 'booking.checked_in'
  | 'booking.checked_out'
  | 'booking.extended'
  | 'booking.no_show'
  | 'booking.amended'
  | 'booking.stay_completed'
  | 'booking.external_code_added'
  | 'booking.non_refundable_updated'
  | 'booking.cancelled_by_updated'
  | 'booking.price_updated'
  | 'payment.recorded'
  | 'payment.corrected'
  | 'payment.reviewed'
  | 'payment.review_reopened'
  | 'cash_shift.expense_recorded'
  | 'cash_shift.expense_voided'
  | 'cash_shift.closed'
  | 'settlement.locked'
  | 'settlement.unlocked'
  | 'inbound_email.handled'
  | 'inbound_email.raw_viewed'
  | 'alert_contact.created'
  | 'alert_contact.removed'
  | 'stay_guest.created'
  | 'stay_guest.updated'
  | 'stay_guest.viewed'
  | 'stay_guest.declared'
  | 'stay_guest.deleted'
  | 'guest_lookup.searched';

export interface AuditEntry {
  hotelId: string;
  /** null khi chưa đăng nhập hoặc chạy lệnh trên máy chủ. */
  actorId: string | null;
  action: AuditAction;
  target?: { type: string; id: string };
  /** Không đưa mật khẩu, token, tên, điện thoại hay giấy tờ khách vào đây. */
  details?: Record<string, string | number | boolean | null>;
}

export interface AuditRecord {
  id: string;
  at: Date;
  action: string;
  actorId: string | null;
  actorCode: string | null;
  targetType: string | null;
  targetId: string | null;
  details: Record<string, unknown>;
}

@Injectable()
export class AuditService {
  constructor(private readonly db: DatabaseService) {}

  /** Ghi trong cùng transaction với thao tác: có thao tác thì chắc chắn có nhật ký. */
  async record(tx: pg.ClientBase, entry: AuditEntry): Promise<void> {
    await tx.query(
      `INSERT INTO audit_log (hotel_id, actor_id, action, target_type, target_id, details)
       VALUES ($1, $2, $3, $4, $5, $6)`,
      [
        entry.hotelId,
        entry.actorId,
        entry.action,
        entry.target?.type ?? null,
        entry.target?.id ?? null,
        JSON.stringify(entry.details ?? {}),
      ],
    );
  }

  /** Mới nhất trước. `before` là id của dòng cuối trang trước. */
  async list(
    hotelId: string,
    limit: number,
    before?: string,
  ): Promise<AuditRecord[]> {
    return this.db.query<AuditRecord>(
      `SELECT a.id, a.created_at AS at, a.action, a.actor_id AS "actorId",
         s.code AS "actorCode", a.target_type AS "targetType",
         a.target_id AS "targetId", a.details
       FROM audit_log a LEFT JOIN staff s ON s.id = a.actor_id
       WHERE a.hotel_id = $1 AND ($2::bigint IS NULL OR a.id < $2)
       ORDER BY a.id DESC LIMIT $3`,
      [hotelId, before ?? null, limit],
    );
  }
}
