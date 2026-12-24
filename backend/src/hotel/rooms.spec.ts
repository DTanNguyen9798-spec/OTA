import { ConflictException, NotFoundException } from '@nestjs/common';
import pg from 'pg';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import { createRoomSchema, createRoomTypeSchema } from './rooms.js';
import { RoomsService } from './rooms.service.js';

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as StaffUser;
const TYPE = { roomTypeId: 'rt-1', code: 'VIP', name: 'Phòng VIP' };
const ROOM = { roomId: 'r-1', roomTypeId: 'rt-1', code: '102' };

const duplicate = (constraint: string) => {
  const error = new pg.DatabaseError('dup', 0, 'error');
  error.code = '23505';
  error.constraint = constraint;
  return error;
};

/** Mỗi phần tử là kết quả (hoặc lỗi) của một câu SQL, theo thứ tự chạy. */
function setup(...results: unknown[]) {
  const txQuery = vi.fn();
  for (const r of results) {
    if (r instanceof Error) txQuery.mockRejectedValueOnce(r);
    else txQuery.mockResolvedValueOnce(r);
  }
  const tx = { query: txQuery };
  const db = {
    transaction: vi.fn((work: (t: unknown) => unknown) => work(tx)),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const service = new RoomsService(db, { record } as unknown as AuditService);
  const sql = () => txQuery.mock.calls.map((c) => c[0] as string);
  return { service, txQuery, record, tx, sql };
}

describe('schema thêm hạng phòng và phòng', () => {
  it('chuẩn hoá mã và tên hạng', () => {
    expect(
      createRoomTypeSchema.parse({
        code: ' vip_2 ',
        name: ' Phòng VIP '.normalize('NFD'),
      }),
    ).toEqual({ code: 'VIP_2', name: 'Phòng VIP'.normalize('NFC') });
  });

  it.each([
    { code: '2VIP', name: 'A' },
    { code: 'VIP-2', name: 'A' },
    { code: '', name: 'A' },
    { code: 'VIP', name: '   ' },
    { code: 'VIP', name: 'A\nB' },
    { code: 'VIP', name: 'A', hotelId: 'hotel-2' },
  ])('từ chối hạng %j', (body) => {
    expect(createRoomTypeSchema.safeParse(body).success).toBe(false);
  });

  it('nhận số phòng nguyên dương', () => {
    expect(createRoomSchema.parse({ code: ' 102 ' })).toEqual({ code: '102' });
  });

  it.each(['0', '-1', '1.5', '0102', 'A1', '', '1234567'])(
    'từ chối số phòng "%s"',
    (code) => {
      expect(createRoomSchema.safeParse({ code }).success).toBe(false);
    },
  );

  it('từ chối hotelId gửi kèm khi thêm phòng', () => {
    expect(
      createRoomSchema.safeParse({ code: '102', hotelId: 'hotel-2' }).success,
    ).toBe(false);
  });
});

describe('RoomsService.createType', () => {
  const input = { code: 'VIP', name: 'Phòng VIP' };

  it('khoá khách sạn, dò tên, rồi thêm và ghi nhật ký', async () => {
    const { service, txQuery, record, tx, sql } = setup(
      { rowCount: 1 },
      { rowCount: 0 },
      { rows: [TYPE] },
    );
    await expect(service.createType(actor, input)).resolves.toEqual(TYPE);

    expect(sql()[0]).toContain('FROM hotels WHERE id = $1 FOR NO KEY UPDATE');
    expect(txQuery.mock.calls[1][1]).toEqual(['hotel-1', 'Phòng VIP']);
    expect(sql()[2]).toContain('INSERT INTO room_types');
    expect(txQuery.mock.calls[2][1]).toEqual(['hotel-1', 'VIP', 'Phòng VIP']);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room_type.created',
      target: { type: 'room_type', id: 'rt-1' },
      details: { code: 'VIP', name: 'Phòng VIP' },
    });
  });

  it('trùng tên: 409, không thêm', async () => {
    const { service, txQuery, record } = setup(
      { rowCount: 1 },
      { rowCount: 1 },
    );
    const error = await service.createType(actor, input).catch((e) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect(error.getResponse().errorCode).toBe('room_type_name_taken');
    expect(txQuery).toHaveBeenCalledTimes(2);
    expect(record).not.toHaveBeenCalled();
  });

  it('trùng mã: 409, không ghi nhật ký', async () => {
    const { service, record } = setup(
      { rowCount: 1 },
      { rowCount: 0 },
      duplicate('room_types_hotel_id_code_key'),
    );
    const error = await service.createType(actor, input).catch((e) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect(error.getResponse().errorCode).toBe('room_type_code_taken');
    expect(record).not.toHaveBeenCalled();
  });
});

describe('RoomsService.createRoom', () => {
  it('khoá hạng trong khách sạn mình trước khi thêm, không tự ghi tồn phòng', async () => {
    const { service, txQuery, record, tx, sql } = setup(
      { rowCount: 1 },
      { rows: [ROOM] },
    );
    await expect(
      service.createRoom(actor, 'rt-1', { code: '102' }),
    ).resolves.toEqual(ROOM);

    expect(sql()[0]).toContain('FOR NO KEY UPDATE');
    expect(txQuery.mock.calls[0][1]).toEqual(['rt-1', 'hotel-1']);
    expect(sql()[1]).toContain('INSERT INTO rooms');
    expect(txQuery.mock.calls[1][1]).toEqual(['hotel-1', 'rt-1', '102']);
    expect(sql().join()).not.toContain('room_availability');
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room.created',
      target: { type: 'room', id: 'r-1' },
      details: { code: '102', roomTypeId: 'rt-1' },
    });
  });

  it('hạng không có hoặc của khách sạn khác: 404, không thêm', async () => {
    const { service, txQuery, record } = setup({ rowCount: 0 });
    await expect(
      service.createRoom(actor, 'rt-x', { code: '102' }),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it('trùng số phòng: 409, không ghi nhật ký', async () => {
    const { service, record } = setup(
      { rowCount: 1 },
      duplicate('rooms_hotel_id_code_key'),
    );
    const error = await service
      .createRoom(actor, 'rt-1', { code: '102' })
      .catch((e) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect(error.getResponse().errorCode).toBe('room_code_taken');
    expect(record).not.toHaveBeenCalled();
  });

  it('lỗi database khác giữ nguyên', async () => {
    const other = duplicate('rang_buoc_khac');
    const { service } = setup({ rowCount: 1 }, other);
    await expect(
      service.createRoom(actor, 'rt-1', { code: '102' }),
    ).rejects.toBe(other);
  });
});
