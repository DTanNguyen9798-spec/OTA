import {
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
import type {
  CreateRoom,
  CreateRoomType,
  RoomCreated,
  RoomTypeCreated,
  UpdateRoomType,
} from './room-setup.js';

const conflict = (message: string, errorCode: string) =>
  new ConflictException({ statusCode: 409, message, errorCode });

/** Trùng mã (ràng buộc UNIQUE của database) thì báo 409, lỗi khác giữ nguyên. */
function rethrow(error: unknown): never {
  if (error instanceof pg.DatabaseError) {
    if (error.constraint === 'room_types_hotel_id_code_key') {
      throw conflict('Mã hạng phòng đã có', 'room_type_code_taken');
    }
    if (error.constraint === 'rooms_hotel_id_code_key') {
      throw conflict(
        'Mã phòng đã có (kể cả phòng đang ngừng)',
        'room_code_taken',
      );
    }
  }
  throw error;
}

/**
 * Thêm hạng phòng và phòng, sửa tên hạng cho khách sạn người đăng nhập. Không nhận `hotelId`
 * từ client; hạng của khách sạn khác trả 404. Chưa có ngừng phòng hay đổi hạng của phòng.
 */
@Injectable()
export class RoomSetupService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly policy: StaffPolicy,
  ) {}

  /** Đầu transaction: người vừa bị khoá, hạ quyền hay đăng xuất không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageRooms(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa hạng phòng và phòng');
    }
  }

  /** Hạng mới xếp cuối danh sách, chưa có phòng nên chưa bán được. */
  async createRoomType(
    actor: StaffUser,
    input: CreateRoomType,
  ): Promise<RoomTypeCreated> {
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        // Hai người thêm hạng cùng lúc thì xếp hàng, không nhận trùng thứ tự.
        await tx.query('SELECT 1 FROM hotels WHERE id = $1 FOR NO KEY UPDATE', [
          actor.hotelId,
        ]);
        const { rows } = await tx.query<RoomTypeCreated>(
          `INSERT INTO room_types (hotel_id, code, name, sort_order)
           VALUES ($1, $2, $3, (
             SELECT COALESCE(max(sort_order), 0) + 1 FROM room_types WHERE hotel_id = $1
           ))
           RETURNING id, code, name, sort_order AS "sortOrder"`,
          [actor.hotelId, input.code, input.name],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room_type.created',
          target: { type: 'room_type', id: rows[0].id },
          details: { code: input.code, name: input.name },
        });
        return rows[0];
      });
    } catch (error) {
      rethrow(error);
    }
  }

  /**
   * Đổi tên hiển thị của hạng. Không đụng phòng, giá, tồn phòng hay đơn đã có.
   * Tên không đổi thì không ghi, không có nhật ký.
   */
  updateRoomType(
    actor: StaffUser,
    roomTypeId: string,
    input: UpdateRoomType,
  ): Promise<RoomTypeCreated> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      // Khoá rồi mới lấy tên cũ, để nhật ký đúng khi hai người sửa cùng lúc.
      const { rows } = await tx.query<RoomTypeCreated>(
        `SELECT id, code, name, sort_order AS "sortOrder" FROM room_types
         WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
        [roomTypeId, actor.hotelId],
      );
      const before = rows[0];
      if (!before) throw new NotFoundException('Không tìm thấy hạng phòng');
      if (before.name === input.name) return before;
      await tx.query(
        `UPDATE room_types SET name = $3 WHERE id = $1 AND hotel_id = $2`,
        [roomTypeId, actor.hotelId, input.name],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room_type.updated',
        target: { type: 'room_type', id: roomTypeId },
        details: { nameFrom: before.name, nameTo: input.name },
      });
      return { ...before, name: input.name };
    });
  }

  /**
   * Phòng mới bán được ngay. Trigger `rooms_refresh_totals` cộng phòng vào mọi block đã có
   * của `room_availability` trong cùng transaction; block chưa có thì đếm phòng lúc tạo.
   * Code không tự ghi tồn phòng.
   */
  async createRoom(actor: StaffUser, input: CreateRoom): Promise<RoomCreated> {
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        // Khoá hạng trước như giữ chỗ và chuyển phòng, để xếp hàng với chúng.
        const { rowCount } = await tx.query(
          `SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
          [input.roomTypeId, actor.hotelId],
        );
        if (!rowCount) throw new NotFoundException('Không tìm thấy hạng phòng');
        const { rows } = await tx.query<RoomCreated>(
          `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3)
           RETURNING id, room_type_id AS "roomTypeId", code, is_active AS "isActive"`,
          [actor.hotelId, input.roomTypeId, input.code],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room.created',
          target: { type: 'room', id: rows[0].id },
          details: { code: input.code, roomTypeId: input.roomTypeId },
        });
        return rows[0];
      });
    } catch (error) {
      rethrow(error);
    }
  }
}
