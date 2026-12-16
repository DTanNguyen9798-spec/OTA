import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  normalizeProfile,
  STAY_GUEST_FIELDS,
  type StayGuestField,
  type StayGuestInput,
  type StayGuestProfile,
} from './stay-guest.schemas.js';

/** Cột database của từng trường hồ sơ. */
const COLUMNS: Record<StayGuestField, string> = {
  fullName: 'full_name',
  birthDate: 'birth_date',
  gender: 'gender',
  documentType: 'document_type',
  documentNumber: 'document_number',
  nationality: 'nationality',
  address: 'address',
  phone: 'phone',
};

/** Không có dữ liệu khách: chỉ để biết lượt ở đã nhập mấy người, còn thiếu trường nào. */
export interface StayGuestSummary {
  id: string;
  bookingRoomId: string;
  missingFields: StayGuestField[];
  createdAt: Date;
  updatedAt: Date;
}

export interface StayGuestList {
  guests: StayGuestSummary[];
}

export interface StayGuestView extends StayGuestSummary {
  profile: StayGuestProfile;
}

const MISSING = `array_remove(ARRAY[${STAY_GUEST_FIELDS.map(
  (f) => `CASE WHEN g.${COLUMNS[f]} IS NULL THEN '${f}' END`,
).join(', ')}], NULL)`;

const SUMMARY = `g.id, g.booking_room_id AS "bookingRoomId",
  ${MISSING} AS "missingFields", g.created_at AS "createdAt",
  g.updated_at AS "updatedAt"`;

/** Ngày sinh đọc ra dạng YYYY-MM-DD, không qua Date (tránh lệch múi giờ). */
const PROFILE = STAY_GUEST_FIELDS.map((f) =>
  f === 'birthDate'
    ? `to_char(g.birth_date, 'YYYY-MM-DD') AS "${f}"`
    : `g.${COLUMNS[f]} AS "${f}"`,
).join(', ');

type Row = StayGuestSummary & StayGuestProfile;

interface StayState {
  status: string;
  /** Lượt này hoặc lượt chuyển phòng tiếp theo còn đang giữ hoặc đang ở. */
  current: boolean;
}

/**
 * Hồ sơ khai lưu trú (mục 5), lưu chữ thường (chốt 15/12/2026). Quyền theo mục 11: khách
 * đang ở (lượt `reserved`, `checked_in`) thì chủ, quản lý, lễ tân; khách cũ thì chủ, quản lý.
 * Chuyển phòng giữa chừng thì hồ sơ đi theo cả chuỗi lượt (`moved_from_id`).
 *
 * Mọi lần xem đầy đủ ghi `stay_guest.viewed`. Nhật ký, lỗi và log không chứa dữ liệu khách.
 */
@Injectable()
export class StayGuestService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly authorization: AuthorizationService,
  ) {}

  async list(actor: StaffUser, bookingRoomId: string): Promise<StayGuestList> {
    await this.authorizeStay(
      actor,
      await this.stayState(
        (sql, params) => this.db.query<StayState>(sql, params),
        actor,
        bookingRoomId,
      ),
    );
    // Hồ sơ nhập ở lượt trước khi chuyển phòng vẫn hiện ở lượt mới.
    const guests = await this.db.query<StayGuestSummary>(
      `WITH RECURSIVE chain AS (
         SELECT id, moved_from_id FROM booking_rooms WHERE id = $1 AND hotel_id = $2
         UNION ALL
         SELECT br.id, br.moved_from_id FROM booking_rooms br
         JOIN chain c ON br.id = c.moved_from_id
       )
       SELECT ${SUMMARY} FROM stay_guests g
       WHERE g.hotel_id = $2 AND g.booking_room_id IN (SELECT id FROM chain)
       ORDER BY g.created_at, g.id`,
      [bookingRoomId, actor.hotelId],
    );
    return { guests };
  }

  async create(
    actor: StaffUser,
    bookingRoomId: string,
    input: StayGuestInput,
  ): Promise<StayGuestView> {
    const profile = normalizeProfile(input);
    return this.db.transaction(async (tx) => {
      const state = await this.stayState(rowsOf(tx), actor, bookingRoomId);
      if (state.status === 'cancelled' || state.status === 'no_show') {
        throw new ConflictException({
          statusCode: 409,
          message: 'Lượt ở đã huỷ hoặc khách không đến, không nhập hồ sơ',
          errorCode: 'stay_not_open',
        });
      }
      await this.authorizeStay(actor, state);
      const columns = STAY_GUEST_FIELDS.map((f) => COLUMNS[f]).join(', ');
      const values = STAY_GUEST_FIELDS.map((_, i) => `$${i + 5}`).join(', ');
      const { rows } = await tx.query<Row>(
        `INSERT INTO stay_guests AS g (hotel_id, booking_room_id, created_by,
           updated_by, ${columns})
         VALUES ($1, $2, $3, $4, ${values}) RETURNING ${SUMMARY}, ${PROFILE}`,
        [
          actor.hotelId,
          bookingRoomId,
          actor.id,
          actor.id,
          ...STAY_GUEST_FIELDS.map((f) => profile[f]),
        ],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.created',
        target: { type: 'stay_guest', id: rows[0].id },
        details: { bookingRoomId },
      });
      return viewOf(rows[0]);
    });
  }

  /** Thay cả hồ sơ. Gửi lại đúng hồ sơ đang có thì không ghi gì. */
  async replace(
    actor: StaffUser,
    id: string,
    input: StayGuestInput,
  ): Promise<StayGuestView> {
    const profile = normalizeProfile(input);
    return this.db.transaction(async (tx) => {
      const { row, state } = await this.load(tx, actor, id, true);
      await this.authorizeStay(actor, state);
      const changed = STAY_GUEST_FIELDS.filter((f) => row[f] !== profile[f]);
      if (changed.length === 0) return viewOf(row);
      const sets = STAY_GUEST_FIELDS.map(
        (f, i) => `${COLUMNS[f]} = $${i + 3}`,
      ).join(', ');
      const { rows } = await tx.query<Row>(
        `UPDATE stay_guests AS g SET updated_by = $2, ${sets}
         WHERE id = $1 RETURNING ${SUMMARY}, ${PROFILE}`,
        [id, actor.id, ...STAY_GUEST_FIELDS.map((f) => profile[f])],
      );
      // Chỉ tên trường đã đổi, không có giá trị.
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.updated',
        target: { type: 'stay_guest', id },
        details: { fields: changed.join(',') },
      });
      return viewOf(rows[0]);
    });
  }

  /** Xem đầy đủ: ghi nhật ký trong cùng transaction, không ghi được thì không trả hồ sơ. */
  async view(actor: StaffUser, id: string): Promise<StayGuestView> {
    return this.db.transaction(async (tx) => {
      const { row, state } = await this.load(tx, actor, id, false);
      await this.authorizeStay(actor, state);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.viewed',
        target: { type: 'stay_guest', id },
        details: { past: !state.current },
      });
      return viewOf(row);
    });
  }

  private async load(
    tx: pg.ClientBase,
    actor: StaffUser,
    id: string,
    forUpdate: boolean,
  ) {
    const { rows } = await tx.query<Row>(
      `SELECT ${SUMMARY}, ${PROFILE}
       FROM stay_guests g WHERE g.id = $1 AND g.hotel_id = $2
       ${forUpdate ? 'FOR UPDATE' : ''}`,
      [id, actor.hotelId],
    );
    if (!rows[0]) throw new NotFoundException('Không tìm thấy hồ sơ khách');
    const state = await this.stayState(
      rowsOf(tx),
      actor,
      rows[0].bookingRoomId,
    );
    return { row: rows[0], state };
  }

  /** Trạng thái lượt ở và cả các lượt chuyển phòng sau nó. Lượt của khách sạn khác: 404. */
  private async stayState(
    query: Query,
    actor: StaffUser,
    bookingRoomId: string,
  ): Promise<StayState> {
    const rows = await query(
      `WITH RECURSIVE chain AS (
         SELECT id, status, 0 AS depth FROM booking_rooms
         WHERE id = $1 AND hotel_id = $2
         UNION ALL
         SELECT br.id, br.status, c.depth + 1 FROM booking_rooms br
         JOIN chain c ON br.moved_from_id = c.id
       )
       SELECT (SELECT status FROM chain WHERE depth = 0) AS status,
         bool_or(status IN ('reserved', 'checked_in')) AS current
       FROM chain`,
      [bookingRoomId, actor.hotelId],
    );
    if (!rows[0]?.status) throw new NotFoundException('Không tìm thấy lượt ở');
    return rows[0];
  }

  /** Route đã chặn ai không xem được giấy tờ khách đang ở; khách cũ cần thêm quyền. */
  private async authorizeStay(actor: StaffUser, state: StayState) {
    if (!state.current) {
      await this.authorization.authorize(
        StaffPolicy,
        'viewPastGuestDocuments',
        actor,
      );
    }
  }
}

type Query = (sql: string, params: unknown[]) => Promise<StayState[]>;

const rowsOf =
  (tx: pg.ClientBase): Query =>
  async (sql, params) =>
    (await tx.query<StayState>(sql, params)).rows;

function viewOf(row: Row): StayGuestView {
  const profile = {} as StayGuestProfile;
  for (const field of STAY_GUEST_FIELDS) profile[field] = row[field];
  return {
    id: row.id,
    bookingRoomId: row.bookingRoomId,
    missingFields: row.missingFields,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    profile,
  };
}
