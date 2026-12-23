import { Injectable } from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import { DatabaseService } from '../database/database.service.js';
import {
  GUEST_APP_CHANNEL,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { StayGuestField } from './stay-guest.schemas.js';
import {
  DECLARATION_STATUS,
  DECLARED_AT,
  type DeclarationStatus,
  MISSING,
} from './stay-guest.service.js';
import {
  PENDING_DECLARATION_LIMIT,
  type PendingDeclarationQuery,
} from './stay-declaration.schemas.js';

/** Một người còn thiếu khai. Không có dữ liệu khách: chỉ thứ tự trong lượt ở. */
export interface PendingGuest {
  id: string;
  /** Thứ tự nhập trong lượt ở (1, 2...), khớp "Khách 1", "Khách 2" ở app. */
  position: number;
  missingFields: StayGuestField[];
  declarationStatus: Exclude<DeclarationStatus, 'declared'>;
  declaredAt: string | null;
  /** Gửi lại khi bấm "Đã khai", để không khai nhầm bản vừa đổi. */
  updatedAt: string;
}

/** Một lượt ở (phòng) còn người chưa khai, hoặc chưa nhập hồ sơ nào. */
export interface PendingStay {
  bookingRoomId: string;
  bookingCode: string;
  roomCode: string;
  checkedInAt: Date;
  checkedOutAt: Date | null;
  /** Số hồ sơ đã nhập. `0` = chưa nhập ai, quầy cần nhập trước khi khai. */
  guestCount: number;
  guests: PendingGuest[];
}

export interface PendingDeclarations {
  stays: PendingStay[];
  /** Còn lượt ở chưa trả về (quá giới hạn). */
  truncated: boolean;
}

/**
 * Ai còn thiếu khai lưu trú (mục 5), chỉ trong khách sạn người gọi. Không có dữ liệu khách,
 * không ghi nhật ký xem (như danh sách `GET /booking-rooms/:id/guests`).
 *
 * - `current`: phòng đang có khách (lượt cuối của chuỗi chuyển phòng đang `checked_in`).
 * - `past`: khách đã trả phòng, mới nhất trước; cần quyền xem khách cũ (chủ, quản lý). Đơn
 *   đang ẩn danh thì không liệt kê (câu 63, 64: A), kể cả lượt chưa nhập hồ sơ nào.
 *
 * Không có hạn khai: tài liệu không nêu, không tự đặt; danh sách chỉ liệt kê.
 */
@Injectable()
export class StayDeclarationService {
  constructor(
    private readonly db: DatabaseService,
    private readonly authorization: AuthorizationService,
  ) {}

  async pending(
    actor: StaffUser,
    query: PendingDeclarationQuery,
  ): Promise<PendingDeclarations> {
    const scope = query.scope ?? 'current';
    // Khách đang ở không bị ẩn danh chặn (câu 63, 64: A), nên chỉ đọc hai nút khi xem khách cũ.
    let hidden = { hotelAnonymous: false, guestAppAnonymous: false };
    if (scope === 'past') {
      await this.authorization.authorize(
        StaffPolicy,
        'viewPastGuestDocuments',
        actor,
      );
      hidden = await readGuestPrivacy(this.db, actor.hotelId);
    }
    const rows = await this.db.query<PendingStay>(
      `WITH RECURSIVE heads AS (
         SELECT br.id, br.booking_id, br.room_id, br.checked_in_at, br.checked_out_at
         FROM booking_rooms br
         JOIN bookings hb ON hb.id = br.booking_id AND hb.hotel_id = br.hotel_id
         WHERE br.hotel_id = $1 AND br.status = $2
           -- Khách cũ của đơn đang ẩn danh: bỏ cả lượt ở, như không tồn tại.
           AND NOT ($4::boolean
             OR ($5::boolean AND hb.channel_code = '${GUEST_APP_CHANNEL}'))
           AND NOT EXISTS (SELECT 1 FROM booking_rooms n WHERE n.moved_from_id = br.id)
       ),
       chain AS (
         SELECT br.id AS head_id, br.id, br.moved_from_id
         FROM booking_rooms br JOIN heads h ON h.id = br.id
         UNION ALL
         SELECT c.head_id, p.id, p.moved_from_id
         FROM booking_rooms p JOIN chain c ON p.id = c.moved_from_id
       ),
       guests AS (
         SELECT c.head_id, g.id, ${MISSING} AS missing,
           ${DECLARATION_STATUS} AS status, ${DECLARED_AT} AS declared_at, g.updated_at,
           row_number() OVER (PARTITION BY c.head_id ORDER BY g.created_at, g.id)
             AS position
         FROM chain c
         JOIN stay_guests g ON g.booking_room_id = c.id AND g.hotel_id = $1
       )
       SELECT h.id AS "bookingRoomId", b.code AS "bookingCode", r.code AS "roomCode",
         h.checked_in_at AS "checkedInAt", h.checked_out_at AS "checkedOutAt",
         (SELECT count(*)::int FROM guests x WHERE x.head_id = h.id) AS "guestCount",
         COALESCE((
           SELECT json_agg(json_build_object(
             'id', x.id, 'position', x.position, 'missingFields', x.missing,
             'declarationStatus', x.status, 'declaredAt', x.declared_at,
             'updatedAt', x.updated_at
           ) ORDER BY x.position)
           FROM guests x WHERE x.head_id = h.id AND x.status <> 'declared'
         ), '[]'::json) AS guests
       FROM heads h
       JOIN bookings b ON b.id = h.booking_id
       JOIN rooms r ON r.id = h.room_id
       -- Chưa nhập ai, hoặc còn người chưa khai / hồ sơ đổi sau lần khai.
       WHERE NOT EXISTS (SELECT 1 FROM guests x WHERE x.head_id = h.id)
         OR EXISTS (
           SELECT 1 FROM guests x WHERE x.head_id = h.id AND x.status <> 'declared'
         )
       ORDER BY ${scope === 'past' ? 'h.checked_out_at DESC' : 'h.checked_in_at'}, h.id
       LIMIT $3`,
      [
        actor.hotelId,
        scope === 'past' ? 'checked_out' : 'checked_in',
        PENDING_DECLARATION_LIMIT + 1,
        hidden.hotelAnonymous,
        hidden.guestAppAnonymous,
      ],
    );
    return {
      stays: rows.slice(0, PENDING_DECLARATION_LIMIT),
      truncated: rows.length > PENDING_DECLARATION_LIMIT,
    };
  }
}
