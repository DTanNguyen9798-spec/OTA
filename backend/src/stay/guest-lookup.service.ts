import { ForbiddenException, Injectable } from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  GUEST_APP_CHANNEL,
  guestDetailsVisible,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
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
  /**
   * Lần nhận phòng gần nhất của phòng khớp (chuỗi chuyển phòng, ưu tiên phòng đang ở);
   * chỉ khớp biệt danh thì của cả đơn. `roomCode` cùng lượt đó.
   */
  lastStayAt: Date;
  roomCode: string | null;
  matchedBy: GuestLookupKind[];
  /** Hồ sơ lưu trú khớp giấy tờ hoặc điện thoại, để mở xem (có ghi nhật ký). Rỗng khi ẩn danh. */
  stayGuestIds: string[];
}

export interface GuestLookupResult {
  results: GuestLookupHit[];
  /** Còn đơn khớp nữa nhưng không trả: gõ cụ thể hơn. */
  truncated: boolean;
}

type Row = Omit<GuestLookupHit, 'guestAnonymous'> & {
  stayGuestName: string | null;
  /** Loại khớp đến từ hồ sơ của phòng đang giữ hoặc đang ở. */
  currentMatchedBy: GuestLookupKind[];
};

/**
 * Lượt `alias` (một phòng của đơn) là khách đang ở: lượt cuối chuỗi chuyển phòng
 * (`moved_from_id`) tính từ nó đang giữ hoặc đang ở. Xét TỪNG phòng, không xét cả đơn:
 * đơn nhiều phòng có phòng khác đang ở không làm hồ sơ phòng đã trả thành "đang ở".
 */
const currentRoom = (alias: string) => `EXISTS (WITH RECURSIVE fwd AS (
    SELECT ${alias}.id AS id, ${alias}.status AS status
    UNION ALL
    SELECT n.id, n.status FROM booking_rooms n
    JOIN fwd ON n.moved_from_id = fwd.id AND n.hotel_id = ${alias}.hotel_id
  )
  SELECT 1 FROM fwd WHERE fwd.status IN ('reserved', 'checked_in')
    AND NOT EXISTS (SELECT 1 FROM booking_rooms nx WHERE nx.moved_from_id = fwd.id))`;

/**
 * Tra khách cũ ở quầy (mục 2 bước 1). Chỉ trong khách sạn của người gọi, chỉ đơn đã nhận
 * phòng (lượt `checked_in`/`checked_out`), so khớp ĐÚNG, tối đa `GUEST_LOOKUP_LIMIT` đơn.
 * Mỗi lần tra ghi `guest_lookup.searched` (không có chuỗi đã gõ) trong cùng transaction.
 *
 * Đơn đang ẩn danh (câu 63, 64: A): hồ sơ của khách cũ không được đem so giấy tờ, điện
 * thoại, như thể không có hồ sơ; chỉ còn tìm được theo biệt danh. Xét theo TỪNG phòng, cùng
 * định nghĩa "đang ở" với `StayGuestService` (chuỗi chuyển phòng còn lượt giữ hoặc đang ở).
 */
@Injectable()
export class GuestLookupService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  async search(actor: StaffUser, query: string): Promise<GuestLookupResult> {
    const terms = lookupTerms(query);
    return this.db.transaction(async (tx) => {
      // Người vừa bị khoá, hạ quyền trong lúc chờ không tra nốt được.
      if (!this.policy.lookupPastGuests(await lockActor(tx, actor))) {
        throw new ForbiddenException('Không có quyền tra khách cũ');
      }
      // Sau khi chờ khoá: vừa bật ẩn danh thì lần tra này đã phải ẩn.
      const privacy = await readGuestPrivacy(
        {
          query: async <T extends pg.QueryResultRow>(
            sql: string,
            params?: unknown[],
          ) => (await tx.query<T>(sql, params)).rows,
        },
        actor.hotelId,
      );
      const { rows } = await tx.query<Row>(
        `WITH RECURSIVE stay_hits AS (
           SELECT br.booking_id, br.id AS booking_room_id,
             g.id AS stay_guest_id, g.full_name AS stay_name,
             CASE WHEN g.document_number = $2 THEN 'document' ELSE 'phone' END AS kind,
             gb.channel_code, ${currentRoom('br')} AS cur
           FROM stay_guests g
           JOIN booking_rooms br ON br.id = g.booking_room_id AND br.hotel_id = g.hotel_id
           JOIN bookings gb ON gb.id = br.booking_id AND gb.hotel_id = g.hotel_id
           -- Hồ sơ nhập trước ở phòng chưa nhận hoặc không đến: khách này chưa từng ở.
           WHERE g.hotel_id = $1 AND br.status IN ('checked_in', 'checked_out') AND (
             g.document_number = $2
             OR regexp_replace(regexp_replace(g.phone, '[^0-9]', '', 'g'),
                  '^(00)?84(2?[0-9]{9})$', '0\\2') = $3)
         ),
         hits AS (
           SELECT booking_id, booking_room_id, stay_guest_id, stay_name, kind, cur
           FROM stay_hits
           -- Câu 63, 64: ẩn danh bật thì khách cũ (theo phòng) không khớp giấy tờ, điện thoại.
           WHERE NOT ($6::boolean
               OR ($7::boolean AND channel_code = '${GUEST_APP_CHANNEL}'))
             OR cur
           UNION ALL
           SELECT b.id, NULL, NULL, NULL, 'nickname', false FROM bookings b
           WHERE b.hotel_id = $1
             AND guest_key(b.guest_nickname, NULL) = guest_key($4, NULL)
         ),
         -- Phòng khớp và các lượt chuyển phòng sau nó (moved_from_id). prio 0: chuỗi đang
         -- ở, 1: chuỗi đã trả. Phòng/giờ trả về lấy theo chuỗi này, không theo cả đơn.
         hit_chain AS (
           SELECT booking_room_id AS id, CASE WHEN cur THEN 0 ELSE 1 END AS prio
           FROM hits WHERE booking_room_id IS NOT NULL
           UNION ALL
           SELECT n.id, c.prio FROM booking_rooms n
           JOIN hit_chain c ON n.moved_from_id = c.id AND n.hotel_id = $1
         )
         SELECT b.id AS "bookingId", b.code AS "bookingCode",
           b.channel_code AS "channelCode", b.guest_nickname AS "guestNickname",
           b.guest_full_name AS "guestFullName",
           (array_agg(h.stay_name ORDER BY h.stay_name)
              FILTER (WHERE h.stay_name IS NOT NULL))[1] AS "stayGuestName",
           array_agg(DISTINCT h.kind)::text[] AS "matchedBy",
           COALESCE(array_agg(DISTINCT h.stay_guest_id::text)
              FILTER (WHERE h.stay_guest_id IS NOT NULL), '{}')::text[] AS "stayGuestIds",
           COALESCE(array_agg(DISTINCT h.kind) FILTER (WHERE h.cur), '{}')::text[]
             AS "currentMatchedBy",
           last.at AS "lastStayAt", last.room_code AS "roomCode"
         FROM hits h
         JOIN bookings b ON b.id = h.booking_id AND b.hotel_id = $1
         CROSS JOIN LATERAL (
           SELECT COALESCE(br.checked_in_at, br.starts_at) AS at, r.code AS room_code
           FROM booking_rooms br LEFT JOIN rooms r ON r.id = br.room_id
           WHERE br.booking_id = b.id AND br.status IN ('checked_in', 'checked_out')
           -- Chỉ khớp biệt danh (không có chuỗi): lượt nhận gần nhất của đơn.
           ORDER BY COALESCE(
               (SELECT min(c.prio) FROM hit_chain c WHERE c.id = br.id), 2),
             1 DESC
           LIMIT 1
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
        // SQL đã lọc; chặn thêm ở đây theo TỪNG phòng: khi ẩn danh chỉ giữ biệt danh và
        // loại khớp từ hồ sơ của phòng đang ở (đơn nhiều phòng có thể có phòng đã trả).
        const matchedBy = visible
          ? row.matchedBy
          : row.matchedBy.filter(
              (k) => k === 'nickname' || row.currentMatchedBy.includes(k),
            );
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
          // Ẩn danh: không trả id hồ sơ lưu trú, kể cả khách đang ở (app không mở hồ sơ
          // từ màn tra khi ẩn danh; hồ sơ khách cũ ẩn danh cũng 404 ở /stay-guests/:id).
          stayGuestIds: visible ? row.stayGuestIds : [],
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
