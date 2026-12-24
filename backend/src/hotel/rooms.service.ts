import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { CreateRoom, CreateRoomType, Room, RoomType } from './rooms.js';

const conflict = (errorCode: string, message: string) =>
  new ConflictException({ statusCode: 409, message, errorCode });

/** Đổi lỗi UNIQUE của đúng ràng buộc này thành 409, lỗi khác giữ nguyên. */
const onDuplicate =
  (constraint: string, toError: () => Error) =>
  (error: unknown): never => {
    if (error instanceof pg.DatabaseError && error.constraint === constraint) {
      throw toError();
    }
    throw error;
  };

/**
 * Thêm hạng phòng và phòng cho khách sạn người đăng nhập. Không nhận `hotelId` từ client;
 * hạng của khách sạn khác trả 404.
 *
 * Không tự ghi `room_availability`: thêm phòng thì trigger `rooms_refresh_totals` cộng số
 * phòng của hạng vào các block từ hiện tại trở đi, trong cùng transaction.
 */
@Injectable()
export class RoomsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  createType(actor: StaffUser, input: CreateRoomType): Promise<RoomType> {
    return this.db.transaction(async (tx) => {
      // Database không có UNIQUE cho tên: khoá dòng khách sạn để hai người cùng thêm phải
      // xếp hàng, rồi mới dò tên bằng câu riêng (câu mới thấy dòng người trước vừa ghi).
      await tx.query('SELECT 1 FROM hotels WHERE id = $1 FOR NO KEY UPDATE', [
        actor.hotelId,
      ]);
      const { rowCount } = await tx.query(
        `SELECT 1 FROM room_types
         WHERE hotel_id = $1 AND lower(btrim(name)) = lower($2) LIMIT 1`,
        [actor.hotelId, input.name],
      );
      if (rowCount) {
        throw conflict('room_type_name_taken', 'Tên hạng phòng đã có');
      }

      // Hạng mới xếp cuối danh sách.
      const { rows } = await tx
        .query<RoomType>(
          `INSERT INTO room_types (hotel_id, code, name, sort_order)
           SELECT $1::uuid, $2::text, $3::text, COALESCE(max(sort_order), 0) + 1
           FROM room_types WHERE hotel_id = $1::uuid
           RETURNING id AS "roomTypeId", code, name`,
          [actor.hotelId, input.code, input.name],
        )
        .catch(
          onDuplicate('room_types_hotel_id_code_key', () =>
            conflict('room_type_code_taken', 'Mã hạng phòng đã có'),
          ),
        );
      const created = rows[0];
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room_type.created',
        target: { type: 'room_type', id: created.roomTypeId },
        details: { code: created.code, name: created.name },
      });
      return created;
    });
  }

  createRoom(
    actor: StaffUser,
    roomTypeId: string,
    input: CreateRoom,
  ): Promise<Room> {
    return this.db.transaction(async (tx) => {
      // Cùng khoá với giữ chỗ và trigger tồn phòng: khoá hạng trước, tồn phòng sau.
      const { rowCount } = await tx.query(
        `SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
        [roomTypeId, actor.hotelId],
      );
      if (!rowCount) throw new NotFoundException('Không tìm thấy hạng phòng');

      const { rows } = await tx
        .query<Room>(
          `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3)
           RETURNING id AS "roomId", room_type_id AS "roomTypeId", code`,
          [actor.hotelId, roomTypeId, input.code],
        )
        .catch(
          onDuplicate('rooms_hotel_id_code_key', () =>
            conflict('room_code_taken', 'Số phòng đã có trong khách sạn'),
          ),
        );
      const created = rows[0];
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room.created',
        target: { type: 'room', id: created.roomId },
        details: { code: created.code, roomTypeId },
      });
      return created;
    });
  }
}
