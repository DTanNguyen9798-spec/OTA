import { randomUUID } from 'node:crypto';
import {
  ConflictException,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { FieldCrypto } from '../crypto/field-crypto.js';
import { DatabaseService } from '../database/database.service.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  missingFields,
  normalizeProfile,
  STAY_GUEST_FIELDS,
  type StayGuestField,
  type StayGuestInput,
  type StayGuestProfile,
} from './stay-guest.schemas.js';

/** Ngữ cảnh (AAD): chép bản mã sang dòng hay khách sạn khác thì không giải mã được. */
export const stayGuestContext = (hotelId: string, id: string) =>
  `stay_guests.profile:${hotelId}:${id}`;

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
  /** false: máy chủ chưa có khoá mã hoá, chưa nhập hay xem hồ sơ được. */
  encryptionAvailable: boolean;
}

export interface StayGuestView extends StayGuestSummary {
  profile: StayGuestProfile;
}

const SUMMARY = `g.id, g.booking_room_id AS "bookingRoomId",
  g.missing_fields AS "missingFields", g.created_at AS "createdAt",
  g.updated_at AS "updatedAt"`;

interface StayState {
  status: string;
  /** Lượt này hoặc lượt chuyển phòng tiếp theo còn đang giữ hoặc đang ở. */
  current: boolean;
}

/**
 * Hồ sơ khai lưu trú (mục 5). Quyền theo mục 11: khách đang ở (lượt `reserved`,
 * `checked_in`) thì chủ, quản lý, lễ tân; khách cũ thì chủ, quản lý. Chuyển phòng giữa chừng
 * thì hồ sơ đi theo cả chuỗi lượt (`moved_from_id`), nên khách vẫn tính là đang ở.
 *
 * Mọi lần xem đầy đủ ghi `stay_guest.viewed`. Nhật ký, lỗi và log không chứa dữ liệu khách.
 */
@Injectable()
export class StayGuestService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly crypto: FieldCrypto,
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
    return { guests, encryptionAvailable: this.crypto.available };
  }

  async create(
    actor: StaffUser,
    bookingRoomId: string,
    input: StayGuestInput,
  ): Promise<StayGuestView> {
    this.requireCrypto();
    const profile = normalizeProfile(input);
    const id = randomUUID();
    const sealed = this.seal(actor.hotelId, id, profile);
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
      const { rows } = await tx.query<StayGuestSummary>(
        `INSERT INTO stay_guests AS g (id, hotel_id, booking_room_id, profile_encrypted,
           missing_fields, created_by, updated_by)
         VALUES ($1, $2, $3, $4, $5, $6, $6) RETURNING ${SUMMARY}`,
        [
          id,
          actor.hotelId,
          bookingRoomId,
          sealed,
          missingFields(profile),
          actor.id,
        ],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.created',
        target: { type: 'stay_guest', id },
        details: { bookingRoomId },
      });
      return { ...rows[0], profile };
    });
  }

  /** Thay cả hồ sơ. Gửi lại đúng hồ sơ đang có thì không ghi gì. */
  async replace(
    actor: StaffUser,
    id: string,
    input: StayGuestInput,
  ): Promise<StayGuestView> {
    this.requireCrypto();
    const profile = normalizeProfile(input);
    return this.db.transaction(async (tx) => {
      const { row, state } = await this.load(tx, actor, id, true);
      await this.authorizeStay(actor, state);
      const old = this.open(actor.hotelId, id, row.profileEncrypted);
      const changed = STAY_GUEST_FIELDS.filter((f) => old[f] !== profile[f]);
      if (changed.length === 0) return { ...summaryOf(row), profile };
      const { rows } = await tx.query<StayGuestSummary>(
        `UPDATE stay_guests AS g SET profile_encrypted = $2, missing_fields = $3,
           updated_by = $4
         WHERE id = $1 RETURNING ${SUMMARY}`,
        [
          id,
          this.seal(actor.hotelId, id, profile),
          missingFields(profile),
          actor.id,
        ],
      );
      // Chỉ tên trường đã đổi, không có giá trị.
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.updated',
        target: { type: 'stay_guest', id },
        details: { fields: changed.join(',') },
      });
      return { ...rows[0], profile };
    });
  }

  /** Xem đầy đủ: ghi nhật ký trong cùng transaction, không ghi được thì không trả hồ sơ. */
  async view(actor: StaffUser, id: string): Promise<StayGuestView> {
    this.requireCrypto();
    return this.db.transaction(async (tx) => {
      const { row, state } = await this.load(tx, actor, id, false);
      await this.authorizeStay(actor, state);
      const profile = this.open(actor.hotelId, id, row.profileEncrypted);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.viewed',
        target: { type: 'stay_guest', id },
        details: { past: !state.current },
      });
      return { ...summaryOf(row), profile };
    });
  }

  private async load(
    tx: pg.ClientBase,
    actor: StaffUser,
    id: string,
    forUpdate: boolean,
  ) {
    const { rows } = await tx.query<
      StayGuestSummary & { profileEncrypted: string }
    >(
      `SELECT ${SUMMARY}, g.profile_encrypted AS "profileEncrypted"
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

  private requireCrypto() {
    if (!this.crypto.available) {
      throw new ServiceUnavailableException({
        statusCode: 503,
        message: 'Máy chủ chưa bật mã hoá, chưa nhập hay xem hồ sơ khách được',
        errorCode: 'field_encryption_unavailable',
      });
    }
  }

  private seal(hotelId: string, id: string, profile: StayGuestProfile) {
    return this.crypto.encrypt(
      JSON.stringify(profile),
      stayGuestContext(hotelId, id),
    );
  }

  private open(hotelId: string, id: string, sealed: string): StayGuestProfile {
    const parsed = JSON.parse(
      this.crypto.decrypt(sealed, stayGuestContext(hotelId, id)),
    ) as Partial<StayGuestProfile>;
    const profile = {} as StayGuestProfile;
    for (const field of STAY_GUEST_FIELDS)
      profile[field] = parsed[field] ?? null;
    return profile;
  }
}

type Query = (sql: string, params: unknown[]) => Promise<StayState[]>;

const rowsOf =
  (tx: pg.ClientBase): Query =>
  async (sql, params) =>
    (await tx.query<StayState>(sql, params)).rows;

function summaryOf(row: StayGuestSummary): StayGuestSummary {
  return {
    id: row.id,
    bookingRoomId: row.bookingRoomId,
    missingFields: row.missingFields,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  };
}
