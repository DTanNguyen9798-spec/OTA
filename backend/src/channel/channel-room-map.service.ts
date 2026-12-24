import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import type {
  CreateChannelRoomMap,
  UpdateChannelRoomMap,
} from './channel-room-map.schemas.js';

export interface ChannelRoomMapView {
  id: string;
  channelCode: string;
  channelName: string;
  /** Tên hạng phòng trong email của kênh. */
  externalName: string;
  roomTypeCode: string;
  roomTypeName: string;
}

export interface HotelChannelRoomMap {
  hotelCode: string;
  hotelName: string;
  /** Hạng phòng của khách sạn, để chọn khi khai. */
  roomTypes: { code: string; name: string }[];
  maps: ChannelRoomMapView[];
}

const SELECT = `SELECT m.id, m.channel_code AS "channelCode", c.name AS "channelName",
    m.external_name AS "externalName", t.code AS "roomTypeCode", t.name AS "roomTypeName"
  FROM channel_room_map m
  JOIN channels c ON c.code = m.channel_code
  JOIN room_types t ON t.id = m.room_type_id`;

/**
 * Tên hạng phòng trong email của kênh ứng với hạng phòng nào của khách sạn
 * (`channel_room_map`, docs/thiet-ke-nhan-don-email.md mục 4). Chỉ quản trị toàn hệ thống
 * sửa, ghi `platform_audit_log`. Đổi hay xoá chỉ ảnh hưởng thư đọc sau đó: booking đã tạo
 * giữ hạng phòng của nó.
 */
@Injectable()
export class ChannelRoomMapService {
  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  list(hotelCode: string): Promise<HotelChannelRoomMap> {
    return this.db.transaction(async (tx) => {
      const hotel = await this.hotel(tx, hotelCode);
      const { rows: roomTypes } = await tx.query<{
        code: string;
        name: string;
      }>(
        `SELECT code, name FROM room_types WHERE hotel_id = $1
         ORDER BY sort_order, code`,
        [hotel.id],
      );
      const { rows: maps } = await tx.query<ChannelRoomMapView>(
        `${SELECT} WHERE m.hotel_id = $1
         ORDER BY lower(c.name), m.channel_code, lower(m.external_name)`,
        [hotel.id],
      );
      return { hotelCode, hotelName: hotel.name, roomTypes, maps };
    });
  }

  create(
    actor: PlatformAdmin,
    hotelCode: string,
    input: CreateChannelRoomMap,
  ): Promise<ChannelRoomMapView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const hotel = await this.hotel(tx, hotelCode);
      const roomTypeId = await this.roomType(tx, hotel.id, input.roomTypeCode);
      const id = await this.insert(tx, hotel.id, roomTypeId, input);
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_room_map.created',
        target: { type: 'hotel', id: hotel.id },
        details: { ...input },
      });
      const { rows } = await tx.query<ChannelRoomMapView>(
        `${SELECT} WHERE m.id = $1`,
        [id],
      );
      return rows[0];
    });
  }

  /** Đổi hạng phòng của một tên đã khai. Không đổi gì thì không ghi nhật ký. */
  update(
    actor: PlatformAdmin,
    hotelCode: string,
    id: string,
    input: UpdateChannelRoomMap,
  ): Promise<ChannelRoomMapView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const hotel = await this.hotel(tx, hotelCode);
      const before = await this.lock(tx, hotel.id, id);
      if (before.roomTypeCode === input.roomTypeCode) return before;
      const roomTypeId = await this.roomType(tx, hotel.id, input.roomTypeCode);
      await tx.query(
        'UPDATE channel_room_map SET room_type_id = $2 WHERE id = $1',
        [id, roomTypeId],
      );
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_room_map.updated',
        target: { type: 'hotel', id: hotel.id },
        details: {
          channelCode: before.channelCode,
          externalName: before.externalName,
          roomTypeCodeFrom: before.roomTypeCode,
          roomTypeCodeTo: input.roomTypeCode,
        },
      });
      const { rows } = await tx.query<ChannelRoomMapView>(
        `${SELECT} WHERE m.id = $1`,
        [id],
      );
      return rows[0];
    });
  }

  /** Xoá xong thì thư mang tên này vào "cần xem tay". Trả về dòng đã xoá. */
  remove(
    actor: PlatformAdmin,
    hotelCode: string,
    id: string,
  ): Promise<ChannelRoomMapView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const hotel = await this.hotel(tx, hotelCode);
      const before = await this.lock(tx, hotel.id, id);
      await tx.query('DELETE FROM channel_room_map WHERE id = $1', [id]);
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_room_map.deleted',
        target: { type: 'hotel', id: hotel.id },
        details: {
          channelCode: before.channelCode,
          externalName: before.externalName,
          roomTypeCode: before.roomTypeCode,
        },
      });
      return before;
    });
  }

  private async insert(
    tx: pg.ClientBase,
    hotelId: string,
    roomTypeId: string,
    input: CreateChannelRoomMap,
  ): Promise<string> {
    try {
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO channel_room_map (hotel_id, channel_code, external_name, room_type_id)
         VALUES ($1, $2, $3, $4) RETURNING id`,
        [hotelId, input.channelCode, input.externalName, roomTypeId],
      );
      return rows[0].id;
    } catch (error) {
      if (!(error instanceof pg.DatabaseError)) throw error;
      if (error.constraint === 'channel_room_map_name_key') {
        throw new ConflictException(
          {
            statusCode: 409,
            message:
              'Tên hạng phòng này của kênh đã khai, hãy sửa dòng đang có',
            errorCode: 'room_name_taken',
          },
          { cause: error },
        );
      }
      if (error.constraint === 'channel_room_map_channel_code_fkey') {
        throw new NotFoundException('Không tìm thấy kênh');
      }
      throw error;
    }
  }

  /** Khoá dòng để nhật ký ghi đúng giá trị cũ khi hai người sửa cùng lúc. */
  private async lock(
    tx: pg.ClientBase,
    hotelId: string,
    id: string,
  ): Promise<ChannelRoomMapView> {
    // Khoá trước, đọc sau: đọc kèm JOIN trong lúc chờ khoá có thể mất dòng vừa đổi hạng.
    const locked = await tx.query(
      'SELECT 1 FROM channel_room_map WHERE id = $1 AND hotel_id = $2 FOR UPDATE',
      [id, hotelId],
    );
    if (locked.rowCount === 0) {
      throw new NotFoundException('Không tìm thấy dòng map hạng phòng');
    }
    const { rows } = await tx.query<ChannelRoomMapView>(
      `${SELECT} WHERE m.id = $1`,
      [id],
    );
    return rows[0];
  }

  private async roomType(tx: pg.ClientBase, hotelId: string, code: string) {
    const { rows } = await tx.query<{ id: string }>(
      'SELECT id FROM room_types WHERE hotel_id = $1 AND code = $2',
      [hotelId, code],
    );
    if (rows.length === 0) {
      throw new NotFoundException('Không tìm thấy hạng phòng');
    }
    return rows[0].id;
  }

  private async hotel(tx: pg.ClientBase, code: string) {
    const { rows } = await tx.query<{ id: string; name: string }>(
      'SELECT id, name FROM hotels WHERE code = $1',
      [code],
    );
    if (rows.length === 0) {
      throw new NotFoundException('Không tìm thấy khách sạn');
    }
    return rows[0];
  }
}
