import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { SaleCapInput } from './room-sales.schemas.js';
import { lockRoomTypesForSale } from './sale-limits.js';

export interface StaffRef {
  id: string;
  displayName: string;
}

export interface RoomLockView {
  roomId: string;
  roomCode: string;
  roomTypeId: string;
  roomTypeName: string;
  locked: boolean;
  /** null khi không khoá. */
  lockedAt: Date | null;
  lockedBy: StaffRef | null;
}

export interface SaleCapView {
  id: string;
  roomTypeId: string;
  rooms: number;
  startsAt: Date;
  endsAt: Date;
  createdAt: Date;
  createdBy: StaffRef | null;
}

export interface SaleCapTypeView {
  roomTypeId: string;
  code: string;
  name: string;
  /** Lần nhập gần nhất của hạng (để app điền sẵn), null khi chưa nhập lần nào. */
  latest: SaleCapView | null;
  /** Đã có lần nhập nào trong hôm nay (theo giờ khách sạn) chưa. */
  enteredToday: boolean;
}

const roomMissing = () => new NotFoundException('Không tìm thấy phòng');
const roomTypeMissing = () =>
  new NotFoundException('Không tìm thấy hạng phòng');

const STAFF_REF = (alias: string) =>
  `CASE WHEN ${alias}.id IS NULL THEN NULL
     ELSE json_build_object('id', ${alias}.id, 'displayName', ${alias}.display_name) END`;

const LOCK_VIEW = `
  SELECT r.id AS "roomId", r.code AS "roomCode", r.room_type_id AS "roomTypeId",
    rt.name AS "roomTypeName", l.room_id IS NOT NULL AS locked,
    l.locked_at AS "lockedAt", ${STAFF_REF('s')} AS "lockedBy"
  FROM rooms r
  JOIN room_types rt ON rt.id = r.room_type_id
  LEFT JOIN room_locks l ON l.room_id = r.id
  LEFT JOIN staff s ON s.id = l.locked_by`;

const CAP_VIEW = `
  SELECT c.id::text AS id, c.room_type_id AS "roomTypeId", c.rooms,
    lower(c.period) AS "startsAt", upper(c.period) AS "endsAt",
    c.created_at AS "createdAt", ${STAFF_REF('s')} AS "createdBy"
  FROM room_sale_caps c LEFT JOIN staff s ON s.id = c.created_by`;

/**
 * Khoá tạm phòng và số phòng mở bán cho app Khách (docs/nghiep-vu-khach-san.md mục 8). Chỉ
 * chặn đơn mới của app; cách tính nằm ở `sale-limits.ts`. Mọi thao tác ghi đều khoá nhân
 * viên (`lockActor`), rồi hạng phòng (cùng khoá với giữ chỗ của app) và ghi nhật ký trong
 * cùng transaction.
 */
@Injectable()
export class RoomSalesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageRoomSales(await lockActor(tx, actor))) {
      throw new ForbiddenException(
        'Không có quyền khoá phòng, nhập số phòng mở bán',
      );
    }
  }

  /** Phòng đang khoá của khách sạn, theo mã phòng. */
  listLocks(hotelId: string): Promise<RoomLockView[]> {
    return this.db.query<RoomLockView>(
      `${LOCK_VIEW} WHERE r.hotel_id = $1 AND l.room_id IS NOT NULL ORDER BY r.code`,
      [hotelId],
    );
  }

  /**
   * Khoá phòng. `created` cho app biết lần này có tạo khoá mới không: đang khoá rồi thì
   * giữ nguyên lần khoá cũ, không ghi nhật ký, và app không được hiện "Hoàn tác".
   */
  lock(
    actor: StaffUser,
    roomId: string,
  ): Promise<RoomLockView & { created: boolean }> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const room = await this.lockRoom(tx, actor.hotelId, roomId);
      const { rowCount } = await tx.query(
        `INSERT INTO room_locks (room_id, hotel_id, locked_by) VALUES ($1, $2, $3)
         ON CONFLICT (room_id) DO NOTHING`,
        [roomId, actor.hotelId, actor.id],
      );
      if (rowCount) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room.locked',
          target: { type: 'room', id: roomId },
          details: { roomCode: room.code, roomTypeId: room.roomTypeId },
        });
      }
      const view = await this.lockView(tx, roomId);
      return { ...view, created: rowCount === 1 };
    });
  }

  /**
   * Hoàn tác đúng lần khoá vừa tạo: chỉ mở khi khoá vẫn là của người này và giờ khoá
   * khớp (đến mili-giây, vì JSON chỉ có mili-giây). Khác thì từ chối, không đè khoá khác.
   */
  undoLock(
    actor: StaffUser,
    roomId: string,
    lockedAt: Date,
  ): Promise<RoomLockView> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const room = await this.lockRoom(tx, actor.hotelId, roomId);
      const { rowCount } = await tx.query(
        `DELETE FROM room_locks
          WHERE room_id = $1 AND locked_by = $2
            AND date_trunc('milliseconds', locked_at) = date_trunc('milliseconds', $3::timestamptz)`,
        [roomId, actor.id, lockedAt],
      );
      if (!rowCount) {
        throw new ConflictException(
          'Khoá đã đổi hoặc không phải khoá của bạn nên không hoàn tác được. Tải lại rồi xem.',
        );
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room.unlocked',
        target: { type: 'room', id: roomId },
        details: {
          roomCode: room.code,
          roomTypeId: room.roomTypeId,
          undo: true,
          lockedAt: lockedAt.toISOString(),
        },
      });
      return this.lockView(tx, roomId);
    });
  }

  /** Mở khoá: app bán lại ngay. Không khoá thì không làm gì, không ghi nhật ký. */
  unlock(actor: StaffUser, roomId: string): Promise<RoomLockView> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const room = await this.lockRoom(tx, actor.hotelId, roomId);
      const { rows } = await tx.query<{ lockedAt: Date }>(
        `DELETE FROM room_locks WHERE room_id = $1 RETURNING locked_at AS "lockedAt"`,
        [roomId],
      );
      if (rows.length > 0) {
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room.unlocked',
          target: { type: 'room', id: roomId },
          details: {
            roomCode: room.code,
            roomTypeId: room.roomTypeId,
            lockedAt: rows[0].lockedAt.toISOString(),
          },
        });
      }
      return this.lockView(tx, roomId);
    });
  }

  /** Mọi hạng của khách sạn, kèm lần nhập gần nhất và hôm nay đã nhập chưa. */
  async listCaps(
    hotelId: string,
  ): Promise<{ today: string; types: SaleCapTypeView[] }> {
    const [hotel] = await this.db.query<{ today: string; timezone: string }>(
      `SELECT to_char((now() AT TIME ZONE timezone)::date, 'YYYY-MM-DD') AS today, timezone
       FROM hotels WHERE id = $1`,
      [hotelId],
    );
    const rows = await this.db.query<
      Omit<SaleCapTypeView, 'latest'> & Partial<SaleCapView>
    >(
      `SELECT rt.id AS "roomTypeId", rt.code, rt.name, c.id, c.rooms,
         c."startsAt", c."endsAt", c."createdAt", c."createdBy",
         COALESCE((c."createdAt" AT TIME ZONE $2)::date = (now() AT TIME ZONE $2)::date, false)
           AS "enteredToday"
       FROM room_types rt
       LEFT JOIN LATERAL (
         ${CAP_VIEW} WHERE c.room_type_id = rt.id
         ORDER BY c.created_at DESC, c.id DESC LIMIT 1
       ) c ON true
       WHERE rt.hotel_id = $1
       ORDER BY rt.sort_order, rt.code`,
      [hotelId, hotel.timezone],
    );
    const types = rows.map((row): SaleCapTypeView => ({
      roomTypeId: row.roomTypeId,
      code: row.code,
      name: row.name,
      latest:
        row.id == null
          ? null
          : {
              id: row.id,
              roomTypeId: row.roomTypeId,
              rooms: row.rooms!,
              startsAt: row.startsAt!,
              endsAt: row.endsAt!,
              createdAt: row.createdAt!,
              createdBy: row.createdBy ?? null,
            },
      enteredToday: row.enteredToday,
    }));
    return { today: hotel.today, types };
  }

  /**
   * Nhập số phòng mở bán của một hạng trong mốc. Chỉ thêm, không sửa lần nhập cũ: lần mới
   * hơn thắng ở phần mốc chồng nhau. Mốc đã qua hết thì không nhận.
   */
  setCap(actor: StaffUser, input: SaleCapInput): Promise<SaleCapView> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const { rows: types } = await tx.query(
        'SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2',
        [input.roomTypeId, actor.hotelId],
      );
      if (types.length === 0) throw roomTypeMissing();
      await lockRoomTypesForSale(tx, [input.roomTypeId]);
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO room_sale_caps (hotel_id, room_type_id, period, rooms, created_by)
         SELECT $1, $2, tstzrange($3, $4, '[)'), $5, $6
         WHERE $4::timestamptz > clock_timestamp()
         RETURNING id::text`,
        [
          actor.hotelId,
          input.roomTypeId,
          input.startsAt,
          input.endsAt,
          input.rooms,
          actor.id,
        ],
      );
      if (rows.length === 0) {
        throw new BadRequestException('Mốc cuối đã qua, hãy kiểm tra lại ngày');
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room_type.sale_cap_set',
        target: { type: 'room_type', id: input.roomTypeId },
        details: {
          rooms: input.rooms,
          startsAt: input.startsAt.toISOString(),
          endsAt: input.endsAt.toISOString(),
        },
      });
      const { rows: view } = await tx.query<SaleCapView>(
        `${CAP_VIEW} WHERE c.id = $1`,
        [rows[0].id],
      );
      return view[0];
    });
  }

  /**
   * Khoá hạng của phòng. Không khoá dòng phòng trước: giữ chỗ, xếp phòng và ngừng phòng đều
   * khoá room_types trước, rooms sau, làm ngược lại thì chờ vòng nhau. Đổi hạng phòng cũng
   * khoá các hạng trước, và không đổi hạng phòng đang khoá.
   */
  private async lockRoom(
    tx: pg.PoolClient,
    hotelId: string,
    roomId: string,
  ): Promise<{ code: string; roomTypeId: string }> {
    const { rows } = await tx.query<{ code: string; roomTypeId: string }>(
      `SELECT code, room_type_id AS "roomTypeId" FROM rooms
       WHERE id = $1 AND hotel_id = $2`,
      [roomId, hotelId],
    );
    if (rows.length === 0) throw roomMissing();
    await lockRoomTypesForSale(tx, [rows[0].roomTypeId]);
    // Đổi hạng (RoomSetupService.updateRoom) có thể vừa xong trong lúc chờ khoá: đọc lại, hạng
    // đã khác thì khoá nhầm hạng, báo thử lại.
    const { rowCount } = await tx.query(
      'SELECT 1 FROM rooms WHERE id = $1 AND room_type_id = $2',
      [roomId, rows[0].roomTypeId],
    );
    if (!rowCount) {
      throw new ConflictException({
        statusCode: 409,
        message: 'Phòng vừa được đổi hạng, hãy thử lại',
        errorCode: 'room_changed',
      });
    }
    return rows[0];
  }

  private async lockView(
    tx: pg.PoolClient,
    roomId: string,
  ): Promise<RoomLockView> {
    const { rows } = await tx.query<RoomLockView>(
      `${LOCK_VIEW} WHERE r.id = $1`,
      [roomId],
    );
    return rows[0];
  }
}
