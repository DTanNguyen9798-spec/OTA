import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import {
  guestDetailsVisible,
  readGuestPrivacy,
} from '../privacy/guest-privacy.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  normalizeProfile,
  STAY_GUEST_FIELDS,
  type StayGuestField,
  type StayGuestInput,
  type StayGuestProfile,
} from './stay-guest.schemas.js';

const GUEST_NOT_FOUND = 'Không tìm thấy hồ sơ khách';
const STAY_NOT_FOUND = 'Không tìm thấy lượt ở';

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

/**
 * Trạng thái khai lưu trú (mục 5): `not_declared` CHƯA KHAI, `declared` ĐÃ KHAI,
 * `outdated` ĐÃ KHAI — HỒ SƠ ĐÃ CẬP NHẬT (hồ sơ đổi sau lần khai cuối).
 */
export const DECLARATION_STATUSES = [
  'not_declared',
  'declared',
  'outdated',
] as const;
export type DeclarationStatus = (typeof DECLARATION_STATUSES)[number];

/** Không có dữ liệu khách: chỉ để biết lượt ở đã nhập mấy người, còn thiếu trường nào. */
export interface StayGuestSummary {
  id: string;
  bookingRoomId: string;
  missingFields: StayGuestField[];
  declarationStatus: DeclarationStatus;
  /** Lần khai cuối, `null` khi chưa khai. */
  declaredAt: Date | null;
  createdAt: Date;
  updatedAt: Date;
}

export interface StayGuestList {
  guests: StayGuestSummary[];
}

export interface StayGuestView extends StayGuestSummary {
  profile: StayGuestProfile;
}

/** Tên các trường còn trống của hồ sơ `g`. */
export const MISSING = `array_remove(ARRAY[${STAY_GUEST_FIELDS.map(
  (f) => `CASE WHEN g.${COLUMNS[f]} IS NULL THEN '${f}' END`,
).join(', ')}], NULL)`;

/**
 * sha256 của hồ sơ `g` (mọi trường, đúng thứ tự `STAY_GUEST_FIELDS`). Chỉ để so hồ sơ đã
 * đổi sau lần khai hay chưa; không trả ra API, không ghi nhật ký.
 */
export const PROFILE_HASH = `encode(sha256(convert_to(json_build_array(${STAY_GUEST_FIELDS.map(
  (f) =>
    f === 'birthDate'
      ? `to_char(g.birth_date, 'YYYY-MM-DD')`
      : `g.${COLUMNS[f]}`,
).join(', ')})::text, 'UTF8')), 'hex')`;

const LAST_HASH = `(SELECT d.profile_hash FROM stay_declarations d
  WHERE d.stay_guest_id = g.id ORDER BY d.id DESC LIMIT 1)`;

/** Trạng thái khai của hồ sơ `g`, tính khi đọc. */
export const DECLARATION_STATUS = `CASE WHEN ${LAST_HASH} IS NULL THEN 'not_declared'
  WHEN ${LAST_HASH} = ${PROFILE_HASH} THEN 'declared' ELSE 'outdated' END`;

export const DECLARED_AT = `(SELECT d.declared_at FROM stay_declarations d
  WHERE d.stay_guest_id = g.id ORDER BY d.id DESC LIMIT 1)`;

const SUMMARY = `g.id, g.booking_room_id AS "bookingRoomId",
  ${MISSING} AS "missingFields",
  ${DECLARATION_STATUS} AS "declarationStatus", ${DECLARED_AT} AS "declaredAt",
  g.created_at AS "createdAt", g.updated_at AS "updatedAt"`;

/** Lượt ở đã nhận phòng (đang ở hoặc đã trả) mới đánh dấu đã khai được. */
const DECLARABLE = new Set(['checked_in', 'checked_out']);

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

  private readonly policy = new StaffPolicy();

  /**
   * Khách cũ mà đơn đang ẩn danh: 404 như lượt ở không tồn tại, xét trước quyền như `view`.
   * Khách đang ở vẫn thấy cả hồ sơ của lượt trước khi chuyển phòng.
   */
  async list(actor: StaffUser, bookingRoomId: string): Promise<StayGuestList> {
    return this.db.transaction(async (tx) => {
      const current = await this.lockReader(tx, actor);
      const state = await this.stayState(rowsOf(tx), actor, bookingRoomId);
      await this.assertPastVisible(
        tx,
        actor,
        bookingRoomId,
        state,
        STAY_NOT_FOUND,
      );
      await this.authorizeStay(current, state);
      // Hồ sơ nhập ở lượt trước khi chuyển phòng vẫn hiện ở lượt mới.
      const { rows: guests } = await tx.query<StayGuestSummary>(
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
    });
  }

  async create(
    actor: StaffUser,
    bookingRoomId: string,
    input: StayGuestInput,
  ): Promise<StayGuestView> {
    const profile = normalizeProfile(input);
    return this.db.transaction(async (tx) => {
      const current = await this.lockWriter(tx, actor);
      // Huỷ đơn và chốt không đến cũng khoá dòng đơn: chờ xong rồi mới đọc trạng thái, để
      // giấy tờ không lọt vào lượt vừa đóng.
      await tx.query(
        `SELECT 1 FROM bookings WHERE hotel_id = $2 AND id =
           (SELECT booking_id FROM booking_rooms WHERE id = $1 AND hotel_id = $2)
         FOR SHARE`,
        [bookingRoomId, actor.hotelId],
      );
      const state = await this.stayState(rowsOf(tx), actor, bookingRoomId);
      if (state.status === 'cancelled' || state.status === 'no_show') {
        throw new ConflictException({
          statusCode: 409,
          message: 'Lượt ở đã huỷ hoặc khách không đến, không nhập hồ sơ',
          errorCode: 'stay_not_open',
        });
      }
      // Khách cũ đang ẩn danh: không thêm hồ sơ, 404 như `list`.
      await this.assertPastVisible(
        tx,
        actor,
        bookingRoomId,
        state,
        STAY_NOT_FOUND,
      );
      await this.authorizeStay(current, state);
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

  /**
   * Thay cả hồ sơ. Gửi lại đúng hồ sơ đang có thì không ghi gì. Khách cũ mà đơn đang ẩn
   * danh: 404 như `view`. `expectedUpdatedAt`: xem `assertUnchanged`.
   */
  async replace(
    actor: StaffUser,
    id: string,
    input: StayGuestInput,
    expectedUpdatedAt?: string,
  ): Promise<StayGuestView> {
    const profile = normalizeProfile(input);
    return this.db.transaction(async (tx) => {
      const current = await this.lockWriter(tx, actor);
      const { row, state } = await this.load(tx, actor, id, true);
      await this.assertPastVisible(tx, actor, row.bookingRoomId, state);
      await this.authorizeStay(current, state);
      const changed = STAY_GUEST_FIELDS.filter((f) => row[f] !== profile[f]);
      // Trước khi so bản: gửi lại vì mất phản hồi thì hồ sơ đã đúng, không báo lỗi.
      if (changed.length === 0) return viewOf(row);
      assertUnchanged(row, expectedUpdatedAt);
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

  /**
   * Xem đầy đủ: ghi nhật ký trong cùng transaction, không ghi được thì không trả hồ sơ.
   * Khách cũ (lượt ở đã đóng) mà đơn đang ẩn danh (hai nút, `guestDetailsVisible`): 404 như
   * hồ sơ không tồn tại, không ghi nhật ký xem. Khách đang ở vẫn xem được (câu 63, 64: A).
   */
  async view(actor: StaffUser, id: string): Promise<StayGuestView> {
    return this.db.transaction(async (tx) => {
      const current = await this.lockReader(tx, actor);
      const { row, state } = await this.load(tx, actor, id, false);
      // Ẩn danh trước quyền: lễ tân mở khách cũ ẩn danh nhận 404, không phải 403.
      await this.assertPastVisible(tx, actor, row.bookingRoomId, state);
      await this.authorizeStay(current, state);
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

  /**
   * Quầy đánh dấu đã khai (mục 5): ghi một lần khai với hash hồ sơ hiện tại. Đã khai và
   * hồ sơ chưa đổi thì không ghi gì (bấm hai lần không thành hai lần khai). Không gửi đi
   * đâu, không bắt đủ trường (tài liệu không nêu điều kiện). Trả bản tóm tắt, không có
   * dữ liệu khách; nhật ký chỉ có số trường còn thiếu. Khách cũ mà đơn đang ẩn danh: 404.
   * `expectedUpdatedAt`: không ghi nhận đã khai cho bản hồ sơ người bấm chưa thấy.
   */
  async declare(
    actor: StaffUser,
    id: string,
    expectedUpdatedAt?: string,
  ): Promise<StayGuestSummary> {
    return this.db.transaction(async (tx) => {
      const current = await lockActor(tx, actor);
      if (!this.policy.declareStayGuests(current)) {
        throw new ForbiddenException('Không có quyền đánh dấu đã khai');
      }
      const { row, state } = await this.load(tx, actor, id, true);
      await this.assertPastVisible(tx, actor, row.bookingRoomId, state);
      if (!DECLARABLE.has(state.status)) {
        throw new ConflictException(
          state.status === 'reserved'
            ? {
                statusCode: 409,
                message: 'Khách chưa nhận phòng, chưa đánh dấu khai được',
                errorCode: 'stay_not_checked_in',
              }
            : {
                statusCode: 409,
                message: 'Lượt ở đã huỷ hoặc khách không đến',
                errorCode: 'stay_not_open',
              },
        );
      }
      await this.authorizeStay(current, state);
      assertUnchanged(row, expectedUpdatedAt);
      if (row.declarationStatus === 'declared') return summaryOf(row);
      await tx.query(
        `INSERT INTO stay_declarations
           (hotel_id, stay_guest_id, profile_hash, declared_by)
         SELECT g.hotel_id, g.id, ${PROFILE_HASH}, $3
         FROM stay_guests g WHERE g.id = $1 AND g.hotel_id = $2`,
        [id, actor.hotelId, actor.id],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.declared',
        target: { type: 'stay_guest', id },
        details: {
          again: row.declarationStatus === 'outdated',
          missingFields: row.missingFields.length,
          past: !state.current,
        },
      });
      const { rows } = await tx.query<StayGuestSummary>(
        `SELECT ${SUMMARY} FROM stay_guests g WHERE g.id = $1`,
        [id],
      );
      return summaryOf(rows[0]);
    });
  }

  /**
   * Chủ xoá cứng hồ sơ nhập nhầm (mục 5). Xoá và ghi `stay_guest.deleted` trong MỘT
   * transaction: ghi nhật ký lỗi thì hồ sơ còn nguyên. Nhật ký chỉ có mã hồ sơ, mã lượt ở,
   * người xoá, thời điểm; không đọc hay chép dữ liệu khách. Không có xoá tự động, không có
   * thời hạn lưu (chưa chốt).
   *
   * Hồ sơ đã đánh dấu khai thì `409 stay_guest_declared`: lần khai chỉ thêm, không xoá
   * (`stay_declarations`), và xoá sẽ mất dấu vết đã khai. Cách xử lý chưa chốt.
   *
   * Khách cũ mà đơn đang ẩn danh: 404 như `view`, không xoá, không ghi nhật ký.
   */
  async remove(actor: StaffUser, id: string): Promise<void> {
    // Kiểm cả ở đây, không chỉ ở route: service gọi từ chỗ khác vẫn chỉ Chủ xoá được.
    await this.authorization.authorize(StaffPolicy, 'deleteStayGuests', actor);
    await this.db.transaction(async (tx) => {
      if (!this.policy.deleteStayGuests(await lockActor(tx, actor))) {
        throw new ForbiddenException('Chỉ Chủ được xoá hồ sơ khách');
      }
      // Khoá dòng bằng câu riêng (như `load`): `declare` cũng khoá dòng này, nên lần khai
      // đang ghi dở hoặc thấy ở câu đọc dưới, hoặc chờ đến khi xoá xong.
      const locked = await tx.query(
        'SELECT 1 FROM stay_guests WHERE id = $1 AND hotel_id = $2 FOR UPDATE',
        [id, actor.hotelId],
      );
      if (!locked.rows[0]) {
        throw new NotFoundException('Không tìm thấy hồ sơ khách');
      }
      const { rows } = await tx.query<{
        bookingRoomId: string;
        declared: boolean;
      }>(
        `SELECT g.booking_room_id AS "bookingRoomId",
           EXISTS (SELECT 1 FROM stay_declarations d WHERE d.stay_guest_id = g.id)
             AS declared
         FROM stay_guests g WHERE g.id = $1 AND g.hotel_id = $2`,
        [id, actor.hotelId],
      );
      // Trước nhánh 409: 409 sẽ lộ là hồ sơ khách cũ ẩn danh có tồn tại và đã khai.
      const { bookingRoomId } = rows[0];
      const state = await this.stayState(rowsOf(tx), actor, bookingRoomId);
      await this.assertPastVisible(tx, actor, bookingRoomId, state);
      if (rows[0].declared) {
        throw new ConflictException({
          statusCode: 409,
          message: 'Hồ sơ đã đánh dấu khai, không xoá được',
          errorCode: 'stay_guest_declared',
        });
      }
      await tx.query(
        'DELETE FROM stay_guests WHERE id = $1 AND hotel_id = $2',
        [id, actor.hotelId],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'stay_guest.deleted',
        target: { type: 'stay_guest', id },
        details: { bookingRoomId },
      });
    });
  }

  /**
   * Đầu transaction, trước mọi khoá khác: đọc lại quyền và phiên, người vừa bị khoá hay hạ
   * quyền không xem, ghi nốt được (tự đăng xuất: xem `lockActor`). Khách cũ thì
   * `authorizeStay` kiểm thêm trên kết quả này.
   */
  private async lockReader(
    tx: pg.ClientBase,
    actor: StaffUser,
    denied = 'Không có quyền xem hồ sơ khách',
  ): Promise<StaffUser> {
    const current = await lockActor(tx, actor);
    if (!this.policy.viewCurrentGuestDocuments(current)) {
      throw new ForbiddenException(denied);
    }
    return current;
  }

  private lockWriter(tx: pg.ClientBase, actor: StaffUser): Promise<StaffUser> {
    return this.lockReader(tx, actor, 'Không có quyền sửa hồ sơ khách');
  }

  private async load(
    tx: pg.ClientBase,
    actor: StaffUser,
    id: string,
    forUpdate: boolean,
  ) {
    // Khoá dòng bằng câu riêng rồi mới đọc: nếu gộp `FOR UPDATE` vào câu đọc, sau khi chờ
    // khoá Postgres chỉ đọc lại dòng hồ sơ, còn trạng thái khai (subquery) vẫn theo ảnh
    // chụp cũ, hai lần bấm cùng lúc thành hai lần khai.
    if (forUpdate) {
      await tx.query(
        'SELECT 1 FROM stay_guests WHERE id = $1 AND hotel_id = $2 FOR UPDATE',
        [id, actor.hotelId],
      );
    }
    const { rows } = await tx.query<Row>(
      `SELECT ${SUMMARY}, ${PROFILE}
       FROM stay_guests g WHERE g.id = $1 AND g.hotel_id = $2`,
      [id, actor.hotelId],
    );
    if (!rows[0]) throw new NotFoundException(GUEST_NOT_FOUND);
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
    if (!rows[0]?.status) throw new NotFoundException(STAY_NOT_FOUND);
    return rows[0];
  }

  /**
   * Chặn ở máy chủ khi khách cũ mà đơn đang ẩn danh: 404 như hồ sơ không tồn tại. Khách
   * đang ở thì bỏ qua (câu 63, 64: A). Lỗi không chứa dữ liệu khách. `notFound`: cùng câu
   * với lỗi "không có" của chỗ gọi (thêm hồ sơ thì là lượt ở).
   */
  private async assertPastVisible(
    tx: pg.ClientBase,
    actor: StaffUser,
    bookingRoomId: string,
    state: StayState,
    message = GUEST_NOT_FOUND,
  ) {
    if (state.current) return;
    // Cùng câu lỗi với "không có" của chỗ gọi (hồ sơ hoặc lượt ở): không lộ hồ sơ có hay
    // không, đơn có ẩn hay không.
    if (!(await this.detailsVisible(tx, actor, bookingRoomId))) {
      throw new NotFoundException(message);
    }
  }

  /** Đơn của lượt ở đang hiện thông tin khách (hai nút ẩn danh). Không thấy đơn: coi như ẩn. */
  private async detailsVisible(
    tx: pg.ClientBase,
    actor: StaffUser,
    bookingRoomId: string,
  ): Promise<boolean> {
    const { rows } = await tx.query<{ channelCode: string }>(
      `SELECT b.channel_code AS "channelCode" FROM booking_rooms br
       JOIN bookings b ON b.id = br.booking_id AND b.hotel_id = br.hotel_id
       WHERE br.id = $1 AND br.hotel_id = $2`,
      [bookingRoomId, actor.hotelId],
    );
    if (!rows[0]) return false;
    const privacy = await readGuestPrivacy(
      {
        query: async <T extends pg.QueryResultRow>(
          sql: string,
          params: unknown[],
        ) => (await tx.query<T>(sql, params)).rows,
      },
      actor.hotelId,
    );
    return guestDetailsVisible(privacy, rows[0].channelCode);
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

/**
 * Hồ sơ đã được người khác sửa từ lúc người gọi đọc (`updatedAt`): 409, không ghi đè. Bỏ
 * trống (app bản cũ) thì không kiểm. Gọi sau khi đã khoá dòng hồ sơ.
 */
function assertUnchanged(row: StayGuestSummary, expected?: string) {
  if (!expected) return;
  // Database giữ micro giây, API trả mili giây: cho lệch 1 ms do làm tròn.
  const gap = new Date(expected).getTime() - row.updatedAt.getTime();
  if (Math.abs(gap) <= 1) return;
  throw new ConflictException({
    statusCode: 409,
    message: 'Hồ sơ vừa được người khác sửa. Mở lại hồ sơ để xem bản mới',
    errorCode: 'stay_guest_changed',
  });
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
    declarationStatus: row.declarationStatus,
    declaredAt: row.declaredAt,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  };
}

function viewOf(row: Row): StayGuestView {
  const profile = {} as StayGuestProfile;
  for (const field of STAY_GUEST_FIELDS) profile[field] = row[field];
  return { ...summaryOf(row), profile };
}
