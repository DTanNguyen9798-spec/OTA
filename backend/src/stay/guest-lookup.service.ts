import { Injectable } from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  GUEST_APP_CHANNEL,
  guestDetailsVisible,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  GUEST_LOOKUP_LIMIT,
  type GuestLookupKind,
  lookupKinds,
  lookupTerms,
} from './guest-lookup.schemas.js';

/** Một đơn cũ khớp. Không có điện thoại, giấy tờ: xem đủ qua `GET /stay-guests/:id`. */
export interface GuestLookupHit {
  bookingId: string;
  bookingCode: string;
  channelCode: string;
  guestNickname: string | null;
  /** `null` khi ẩn danh (hai nút, `guestDetailsVisible`). */
  guestFullName: string | null;
  guestAnonymous: boolean;
  /** Lần nhận phòng gần nhất của đơn. */
  lastStayAt: Date;
  roomCode: string | null;
  matchedBy: GuestLookupKind[];
  /** Hồ sơ lưu trú khớp giấy tờ hoặc điện thoại, để mở xem (có ghi nhật ký). */
  stayGuestIds: string[];
}

export interface GuestLookupResult {
  results: GuestLookupHit[];
  /** Còn đơn khớp nữa nhưng không trả: gõ cụ thể hơn. */
  truncated: boolean;
}

type Row = Omit<GuestLookupHit, 'guestAnonymous'> & {
  stayGuestName: string | null;
  /** Đơn còn lượt đang giữ hoặc đang ở. */
  current: boolean;
};

/** Đơn `alias` còn lượt đang giữ hoặc đang ở: khách đang ở, ẩn danh không chặn tra. */
const currentStay = (alias: string) => `EXISTS (SELECT 1 FROM booking_rooms cur
  WHERE cur.booking_id = ${alias}.id AND cur.hotel_id = ${alias}.hotel_id
    AND cur.status IN ('reserved', 'checked_in'))`;

/**
 * Tra khách cũ ở quầy (mục 2 bước 1). Chỉ trong khách sạn của người gọi, chỉ đơn đã nhận
 * phòng (lượt `checked_in`/`checked_out`), so khớp ĐÚNG, tối đa `GUEST_LOOKUP_LIMIT` đơn.
 * Mỗi lần tra ghi `guest_lookup.searched` (không có chuỗi đã gõ) trong cùng transaction.
 */
@Injectable()
export class GuestLookupService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  async search(actor: StaffUser, query: string): Promise<GuestLookupResult> {
    const terms = lookupTerms(query);
    const privacy = await readGuestPrivacy(this.db, actor.hotelId);
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<Row>(
        `WITH hits AS (
           SELECT br.booking_id, g.id AS stay_guest_id, g.full_name AS stay_name,
             CASE WHEN g.document_number = $2 THEN 'document' ELSE 'phone' END AS kind
           FROM stay_guests g
           JOIN booking_rooms br ON br.id = g.booking_room_id AND br.hotel_id = g.hotel_id
           JOIN bookings gb ON gb.id = br.booking_id AND gb.hotel_id = g.hotel_id
           WHERE g.hotel_id = $1 AND (
             g.document_number = $2
             OR regexp_replace(regexp_replace(g.phone, '[^0-9]', '', 'g'),
                  '^84([0-9]{9})$', '0\\1') = $3)
             -- Câu 63, 64: ẩn danh bật thì khách cũ không khớp theo giấy tờ, điện thoại.
             AND (NOT ($6::boolean
                 OR ($7::boolean AND gb.channel_code = '${GUEST_APP_CHANNEL}'))
               OR ${currentStay('gb')})
           UNION ALL
           SELECT b.id, NULL, NULL, 'nickname' FROM bookings b
           WHERE b.hotel_id = $1
             AND guest_key(b.guest_nickname, NULL) = guest_key($4, NULL)
         )
         SELECT b.id AS "bookingId", b.code AS "bookingCode",
           b.channel_code AS "channelCode", b.guest_nickname AS "guestNickname",
           b.guest_full_name AS "guestFullName",
           (array_agg(h.stay_name ORDER BY h.stay_name)
              FILTER (WHERE h.stay_name IS NOT NULL))[1] AS "stayGuestName",
           array_agg(DISTINCT h.kind)::text[] AS "matchedBy",
           COALESCE(array_agg(DISTINCT h.stay_guest_id::text)
              FILTER (WHERE h.stay_guest_id IS NOT NULL), '{}')::text[] AS "stayGuestIds",
           last.at AS "lastStayAt", last.room_code AS "roomCode",
           ${currentStay('b')} AS current
         FROM hits h
         JOIN bookings b ON b.id = h.booking_id AND b.hotel_id = $1
         CROSS JOIN LATERAL (
           SELECT COALESCE(br.checked_in_at, br.starts_at) AS at, r.code AS room_code
           FROM booking_rooms br LEFT JOIN rooms r ON r.id = br.room_id
           WHERE br.booking_id = b.id AND br.status IN ('checked_in', 'checked_out')
           ORDER BY 1 DESC LIMIT 1
         ) last
         GROUP BY b.id, last.at, last.room_code
         ORDER BY last.at DESC, b.id
         LIMIT $5`,
        [
          actor.hotelId,
          terms.document,
          terms.phone,
          terms.nickname,
          GUEST_LOOKUP_LIMIT + 1,
          privacy.hotelAnonymous,
          privacy.guestAppAnonymous,
        ],
      );
      const truncated = rows.length > GUEST_LOOKUP_LIMIT;
      const results = rows.slice(0, GUEST_LOOKUP_LIMIT).flatMap((row) => {
        const visible = guestDetailsVisible(privacy, row.channelCode);
        // SQL đã lọc; chặn thêm ở đây: khách cũ khi ẩn danh chỉ còn khớp theo biệt danh.
        const hidePast = !visible && !row.current;
        const matchedBy = hidePast
          ? row.matchedBy.filter((k) => k === 'nickname')
          : row.matchedBy;
        if (matchedBy.length === 0) return [];
        return {
          bookingId: row.bookingId,
          bookingCode: row.bookingCode,
          channelCode: row.channelCode,
          guestNickname: row.guestNickname,
          guestFullName: visible
            ? (row.guestFullName ?? row.stayGuestName)
            : null,
          guestAnonymous: !visible,
          lastStayAt: row.lastStayAt,
          roomCode: row.roomCode,
          matchedBy,
          stayGuestIds: hidePast ? [] : row.stayGuestIds,
        };
      });
      // Chỉ loại đã thử và số kết quả, không có chuỗi đã gõ.
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'guest_lookup.searched',
        details: {
          kinds: lookupKinds(terms).join(','),
          results: results.length,
          truncated,
        },
      });
      return { results, truncated };
    });
  }
}
