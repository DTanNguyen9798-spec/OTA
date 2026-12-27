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
  /** Tên dễ đọc của các id có trong dòng này (đích và chi tiết). Không có thì thiếu khoá đó. */
  labels: Record<string, string>;
}

const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

/**
 * Tên của một id trong khách sạn $1: mã đơn, mã phòng, tên hạng, mã nhân viên, tên khu vực.
 * Lượt ở và hồ sơ lưu trú trả mã đơn. Không bao giờ trả tên hay giấy tờ khách.
 */
const LABELS = `
  SELECT id, code AS label FROM bookings WHERE hotel_id = $1 AND id = ANY ($2::uuid[])
  UNION ALL
  SELECT br.id, b.code FROM booking_rooms br JOIN bookings b ON b.id = br.booking_id
  WHERE br.hotel_id = $1 AND br.id = ANY ($2::uuid[])
  UNION ALL
  SELECT g.id, b.code FROM stay_guests g
    JOIN booking_rooms br ON br.id = g.booking_room_id
    JOIN bookings b ON b.id = br.booking_id
  WHERE br.hotel_id = $1 AND g.id = ANY ($2::uuid[])
  UNION ALL
  SELECT id, code FROM rooms WHERE hotel_id = $1 AND id = ANY ($2::uuid[])
  UNION ALL
  SELECT id, name FROM room_types WHERE hotel_id = $1 AND id = ANY ($2::uuid[])
  UNION ALL
  SELECT id, code FROM staff WHERE hotel_id = $1 AND id = ANY ($2::uuid[])
  UNION ALL
  SELECT id, name FROM areas WHERE id = ANY ($2::uuid[])`;

const idsOf = (row: Omit<AuditRecord, 'labels'>): string[] =>
  [row.targetId, ...Object.values(row.details)].filter(
    (value): value is string => typeof value === 'string' && UUID.test(value),
  );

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
    const rows = await this.db.query<Omit<AuditRecord, 'labels'>>(
      `SELECT a.id, a.created_at AS at, a.action, a.actor_id AS "actorId",
         s.code AS "actorCode", a.target_type AS "targetType",
         a.target_id AS "targetId", a.details
       FROM audit_log a LEFT JOIN staff s ON s.id = a.actor_id
       WHERE a.hotel_id = $1 AND ($2::bigint IS NULL OR a.id < $2)
       ORDER BY a.id DESC LIMIT $3`,
      [hotelId, before ?? null, limit],
    );
    const ids = [...new Set(rows.flatMap(idsOf))];
    const found = ids.length
      ? await this.db.query<{ id: string; label: string }>(LABELS, [
          hotelId,
          ids,
        ])
      : [];
    const labels = new Map(found.map(({ id, label }) => [id, label]));
    return rows.map((row) => ({
      ...row,
      labels: Object.fromEntries(
        idsOf(row).flatMap((id) => {
          const label = labels.get(id);
          return label === undefined ? [] : [[id, label]];
        }),
      ),
    }));
  }
}
