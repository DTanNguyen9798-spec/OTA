import {
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import type { AuditService } from '../audit/audit.service.js';
import type { BookingService } from '../booking/booking.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  createRoomSchema,
  createRoomTypeSchema,
  updateRoomSchema,
  updateRoomTypeSchema,
} from './room-setup.js';
import { RoomSetupService } from './room-setup.service.js';

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));

const actor = {
  id: 'staff-1',
  hotelId: 'hotel-1',
  role: 'manager',
  permissions: [],
} as unknown as StaffUser;
const TYPE_ID = '00000000-0000-4000-8000-000000000001';

const duplicate = (constraint: string) =>
  Object.assign(new pg.DatabaseError('duplicate key', 0, 'error'), {
    code: '23505',
    constraint,
  });

function setup(...answers: (object | Error)[]) {
  const txQuery = vi.fn();
  for (const answer of answers) {
    if (answer instanceof Error) txQuery.mockRejectedValueOnce(answer);
    else txQuery.mockResolvedValueOnce(answer);
  }
  const tx = { query: txQuery };
  const db = {
    transaction: vi.fn((work: (t: unknown) => unknown) => work(tx)),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const releaseExpiredHolds = vi.fn().mockResolvedValue(0);
  const service = new RoomSetupService(
    db,
    { record } as unknown as AuditService,
    new StaffPolicy(),
    { releaseExpiredHolds, overstayMinutes: 30 } as unknown as BookingService,
  );
  return { service, txQuery, record, tx, releaseExpiredHolds };
}

beforeEach(() => {
  vi.mocked(lockActor).mockReset().mockResolvedValue(actor);
});

describe('RoomSetupService đọc lại quyền trong transaction', () => {
  it.each([
    [
      'createRoomType',
      (s: RoomSetupService) =>
        s.createRoomType(actor, { code: 'VIP', name: 'VIP' }),
    ],
    [
      'updateRoomType',
      (s: RoomSetupService) =>
        s.updateRoomType(actor, TYPE_ID, { name: 'Mới' }),
    ],
    [
      'createRoom',
      (s: RoomSetupService) =>
        s.createRoom(actor, { roomTypeId: TYPE_ID, code: '105' }),
    ],
    [
      'updateRoom',
      (s: RoomSetupService) => s.updateRoom(actor, 'r-1', { isActive: false }),
    ],
  ])('%s: vừa bị hạ quyền thì 403, không đụng dữ liệu', async (_, call) => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'receptionist' });
    const { service, txQuery, record, tx } = setup();
    await expect(call(service)).rejects.toBeInstanceOf(ForbiddenException);
    expect(lockActor).toHaveBeenCalledWith(tx, actor);
    expect(txQuery).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });
});

describe('createRoomTypeSchema', () => {
  it('cắt khoảng trắng, viết hoa mã', () => {
    expect(
      createRoomTypeSchema.parse({ code: ' vip_1 ', name: ' Phòng VIP ' }),
    ).toEqual({ code: 'VIP_1', name: 'Phòng VIP' });
  });

  it.each([
    {},
    { code: 'VIP' },
    { code: '', name: 'VIP' },
    { code: '1VIP', name: 'VIP' },
    { code: 'VIP-1', name: 'VIP' },
    { code: 'A'.repeat(33), name: 'VIP' },
    { code: 'VIP', name: '   ' },
    { code: 'VIP', name: 'a'.repeat(101) },
    { code: 'VIP', name: 'VIP', hotelId: 'hotel-2' },
  ])('từ chối %j', (body) => {
    expect(createRoomTypeSchema.safeParse(body).success).toBe(false);
  });
});

describe('createRoomSchema', () => {
  it('cắt khoảng trắng, viết hoa mã', () => {
    expect(
      createRoomSchema.parse({ roomTypeId: TYPE_ID, code: ' 1a-02 ' }),
    ).toEqual({ roomTypeId: TYPE_ID, code: '1A-02' });
  });

  it.each([
    {},
    { roomTypeId: TYPE_ID },
    { roomTypeId: 'x', code: '102' },
    { roomTypeId: TYPE_ID, code: 102 },
    { roomTypeId: TYPE_ID, code: '' },
    { roomTypeId: TYPE_ID, code: '-' },
    { roomTypeId: TYPE_ID, code: '10 2' },
    { roomTypeId: TYPE_ID, code: '102,202' },
    { roomTypeId: TYPE_ID, code: '1'.repeat(17) },
    { roomTypeId: TYPE_ID, code: '102', isActive: false },
  ])('từ chối %j', (body) => {
    expect(createRoomSchema.safeParse(body).success).toBe(false);
  });
});

describe('RoomSetupService.createRoomType', () => {
  const input = { code: 'VIP', name: 'VIP' };
  const created = { id: 'rt-1', ...input, sortOrder: 4 };

  it('khoá khách sạn, thêm hạng, ghi nhật ký trong cùng transaction', async () => {
    const { service, txQuery, record, tx } = setup({}, { rows: [created] });
    await expect(service.createRoomType(actor, input)).resolves.toEqual(
      created,
    );
    expect(txQuery.mock.calls[0]).toEqual([
      expect.stringContaining('FROM hotels WHERE id = $1 FOR NO KEY UPDATE'),
      ['hotel-1'],
    ]);
    expect(txQuery.mock.calls[1][1]).toEqual(['hotel-1', 'VIP', 'VIP']);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room_type.created',
      target: { type: 'room_type', id: 'rt-1' },
      details: { code: 'VIP', name: 'VIP' },
    });
  });

  it('trùng mã thì 409 room_type_code_taken, không ghi nhật ký', async () => {
    const { service, record } = setup(
      {},
      duplicate('room_types_hotel_id_code_key'),
    );
    const error: unknown = await service
      .createRoomType(actor, input)
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode: 'room_type_code_taken',
    });
    expect(record).not.toHaveBeenCalled();
  });

  it('lỗi database khác thì giữ nguyên', async () => {
    const other = duplicate('khac');
    const { service } = setup({}, other);
    await expect(service.createRoomType(actor, input)).rejects.toBe(other);
  });
});

describe('updateRoomTypeSchema', () => {
  it('cắt khoảng trắng tên', () => {
    expect(updateRoomTypeSchema.parse({ name: ' Phòng VIP ' })).toEqual({
      name: 'Phòng VIP',
    });
  });

  it('cắt khoảng trắng, chuẩn xuống dòng, bỏ tiện ích trùng', () => {
    expect(
      updateRoomTypeSchema.parse({
        description: ' Dòng 1\r\nDòng 2 ',
        amenities: [' Wi-Fi ', 'TV', 'wi-fi'],
      }),
    ).toEqual({
      description: 'Dòng 1\nDòng 2',
      amenities: ['Wi-Fi', 'TV'],
    });
  });

  it('nhận đúng mức tối đa, và nhận rỗng để xoá', () => {
    const amenities = Array.from({ length: 20 }, (_, i) =>
      String(i).padEnd(40, 'a'),
    );
    const max = { description: '😀'.repeat(500), amenities };
    expect(updateRoomTypeSchema.parse(max)).toEqual(max);
    expect(
      updateRoomTypeSchema.parse({ description: ' ', amenities: [] }),
    ).toEqual({ description: '', amenities: [] });
  });

  it.each([
    {},
    { description: 'a'.repeat(501) },
    { description: 'a\u0000b' },
    { description: null },
    { amenities: 'TV' },
    { amenities: [''] },
    { amenities: ['  '] },
    { amenities: ['a\nb'] },
    { amenities: ['---'] },
    { amenities: ['TV', '😀'] },
    { expected: { description: '', amenities: [] } },
    { name: 'VIP', expected: { description: '' } },
    { amenities: ['a'.repeat(41)] },
    { amenities: Array.from({ length: 21 }, (_, i) => `muc ${i}`) },
    { name: '   ' },
    { name: 'a'.repeat(101) },
    { name: 'VIP', code: 'VIP2' },
    { name: 'VIP', hotelId: 'hotel-2' },
  ])('từ chối %j', (body) => {
    expect(updateRoomTypeSchema.safeParse(body).success).toBe(false);
  });
});

describe('RoomSetupService.updateRoomType', () => {
  const before = {
    id: TYPE_ID,
    code: 'VIP',
    name: 'Cũ',
    sortOrder: 4,
    description: 'Mô tả cũ',
    amenities: ['TV'],
  };

  it('khoá hạng của khách sạn mình, đổi tên, ghi nhật ký cũ và mới', async () => {
    const { service, txQuery, record, tx } = setup({ rows: [before] }, {});
    await expect(
      service.updateRoomType(actor, TYPE_ID, { name: 'Mới' }),
    ).resolves.toEqual({ ...before, name: 'Mới' });
    expect(txQuery.mock.calls).toEqual([
      [expect.stringContaining('FOR NO KEY UPDATE'), [TYPE_ID, 'hotel-1']],
      [
        expect.stringContaining('UPDATE room_types SET name = $3'),
        [TYPE_ID, 'hotel-1', 'Mới', 'Mô tả cũ', ['TV']],
      ],
    ]);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room_type.updated',
      target: { type: 'room_type', id: TYPE_ID },
      details: { nameFrom: 'Cũ', nameTo: 'Mới' },
    });
  });

  it('sửa mô tả và tiện ích, không gửi tên thì giữ tên', async () => {
    const { service, txQuery, record, tx } = setup({ rows: [before] }, {});
    await expect(
      service.updateRoomType(actor, TYPE_ID, {
        description: '',
        amenities: ['TV', 'Wi-Fi'],
      }),
    ).resolves.toEqual({
      ...before,
      description: '',
      amenities: ['TV', 'Wi-Fi'],
    });
    expect(txQuery.mock.calls[1][1]).toEqual([
      TYPE_ID,
      'hotel-1',
      'Cũ',
      '',
      ['TV', 'Wi-Fi'],
    ]);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room_type.updated',
      target: { type: 'room_type', id: TYPE_ID },
      details: {
        descriptionFrom: 'Mô tả cũ',
        descriptionTo: '',
        amenitiesFrom: 'TV',
        amenitiesTo: 'TV, Wi-Fi',
      },
    });
  });

  it('expected khớp thì ghi', async () => {
    const { service, txQuery } = setup({ rows: [before] }, {});
    await service.updateRoomType(actor, TYPE_ID, {
      description: 'Mới',
      expected: { description: 'Mô tả cũ', amenities: ['TV'] },
    });
    expect(txQuery).toHaveBeenCalledTimes(2);
  });

  it.each([
    { description: 'Khác', amenities: ['TV'] },
    { description: 'Mô tả cũ', amenities: [] },
  ])('expected đã cũ %j thì 409, không ghi', async (expected) => {
    const { service, txQuery, record } = setup({ rows: [before] });
    const error: unknown = await service
      .updateRoomType(actor, TYPE_ID, { description: 'Mới', expected })
      .catch((e: unknown) => e);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode: 'room_type_info_changed',
    });
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it('gửi lại nội dung đã lưu với expected cũ thì không 409', async () => {
    const { service, record } = setup({ rows: [before] });
    await expect(
      service.updateRoomType(actor, TYPE_ID, {
        description: 'Mô tả cũ',
        expected: { description: '', amenities: [] },
      }),
    ).resolves.toEqual(before);
    expect(record).not.toHaveBeenCalled();
  });

  it('tên không đổi thì trả nguyên, không ghi gì', async () => {
    const { service, txQuery, record } = setup({ rows: [before] });
    await expect(
      service.updateRoomType(actor, TYPE_ID, { name: 'Cũ' }),
    ).resolves.toEqual(before);
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it('hạng không có hoặc của khách sạn khác thì 404, không sửa gì', async () => {
    const { service, txQuery, record } = setup({ rows: [] });
    await expect(
      service.updateRoomType(actor, TYPE_ID, { name: 'Mới' }),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });
});

describe('RoomSetupService.createRoom', () => {
  const input = { roomTypeId: TYPE_ID, code: '105' };
  const created = { id: 'r-1', ...input, isActive: true };

  it('khoá hạng của khách sạn mình trước, rồi mới thêm phòng và ghi nhật ký', async () => {
    const { service, txQuery, record, tx } = setup(
      { rowCount: 1 },
      { rows: [created] },
    );
    await expect(service.createRoom(actor, input)).resolves.toEqual(created);
    expect(txQuery.mock.calls[0]).toEqual([
      expect.stringContaining('FOR NO KEY UPDATE'),
      [TYPE_ID, 'hotel-1'],
    ]);
    expect(txQuery.mock.calls[1]).toEqual([
      expect.stringContaining('INSERT INTO rooms'),
      ['hotel-1', TYPE_ID, '105'],
    ]);
    // Tồn phòng do trigger rooms_refresh_totals tính, code không tự ghi.
    expect(txQuery).toHaveBeenCalledTimes(2);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room.created',
      target: { type: 'room', id: 'r-1' },
      details: { code: '105', roomTypeId: TYPE_ID },
    });
  });

  it('hạng không có hoặc của khách sạn khác thì 404, không thêm gì', async () => {
    const { service, txQuery, record } = setup({ rowCount: 0 });
    await expect(service.createRoom(actor, input)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it('trùng mã phòng thì 409 room_code_taken, không ghi nhật ký', async () => {
    const { service, record } = setup(
      { rowCount: 1 },
      duplicate('rooms_hotel_id_code_key'),
    );
    const error: unknown = await service
      .createRoom(actor, input)
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode: 'room_code_taken',
    });
    expect(record).not.toHaveBeenCalled();
  });
});

describe('updateRoomSchema', () => {
  it('nhận một hoặc nhiều trường, mã cắt khoảng trắng và viết hoa', () => {
    expect(updateRoomSchema.parse({ isActive: false })).toEqual({
      isActive: false,
    });
    expect(
      updateRoomSchema.parse({ code: ' p-101 ', roomTypeId: TYPE_ID }),
    ).toEqual({ code: 'P-101', roomTypeId: TYPE_ID });
  });

  it.each([
    {},
    { isActive: 'false' },
    { isActive: 0 },
    { isActive: null },
    { code: '' },
    { code: 'A B' },
    { code: '-A' },
    { code: 'A'.repeat(17) },
    { roomTypeId: 'x' },
    { isActive: true, hotelId: 'hotel-2' },
  ])('từ chối %j', (body) => {
    expect(updateRoomSchema.safeParse(body).success).toBe(false);
  });
});

describe('RoomSetupService.updateRoom', () => {
  const NEW_TYPE = '00000000-0000-4000-8000-000000000002';
  const room = (isActive: boolean, over: object = {}) => ({
    id: 'r-1',
    roomTypeId: TYPE_ID,
    code: '105',
    isActive,
    ...over,
  });
  const types = {
    rows: [
      { id: TYPE_ID, code: 'STD' },
      { id: NEW_TYPE, code: 'VIP' },
    ],
  };
  const oldType = { rows: [{ id: TYPE_ID, code: 'STD' }] };
  const free = { rows: [{ used: false, locked: false }] };
  const broken = (constraint: string) =>
    Object.assign(new pg.DatabaseError('check', 0, 'error'), {
      code: '23514',
      constraint,
    });
  const off = { isActive: false };
  const sqlOf = (txQuery: ReturnType<typeof vi.fn>) =>
    txQuery.mock.calls.map((call) => call[0] as string);

  it('ngừng: nhả chỗ giữ hết hạn, khoá hạng trước phòng, kiểm tồn rồi mới ghi nhật ký', async () => {
    const { service, txQuery, record, tx, releaseExpiredHolds } = setup(
      oldType,
      { rows: [room(true)] },
      {},
      { rowCount: 0 },
    );
    await expect(service.updateRoom(actor, 'r-1', off)).resolves.toEqual(
      room(false),
    );
    expect(releaseExpiredHolds).toHaveBeenCalledWith('hotel-1');
    const sql = sqlOf(txQuery);
    expect(sql).toHaveLength(4);
    expect(sql[0]).toMatch(
      /FROM room_types[\s\S]*ORDER BY id FOR NO KEY UPDATE/,
    );
    expect(txQuery.mock.calls[0][1]).toEqual(['r-1', 'hotel-1', null]);
    expect(sql[1]).toMatch(/FROM rooms[\s\S]*FOR NO KEY UPDATE/);
    expect(sql[2]).toContain('UPDATE rooms SET is_active = $3');
    expect(txQuery.mock.calls[2][1]).toEqual(['r-1', 'hotel-1', false]);
    // Tồn phòng do trigger tính, code chỉ đọc lại.
    expect(sql.join()).not.toMatch(/(UPDATE|INSERT INTO) room_availability/);
    expect(txQuery.mock.calls[3][1]).toEqual([TYPE_ID, 'hotel-1', 30]);
    expect(record).toHaveBeenCalledTimes(1);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room.deactivated',
      target: { type: 'room', id: 'r-1' },
      details: { code: '105', roomTypeId: TYPE_ID },
    });
  });

  it('bật lại: không cần nhả chỗ hay kiểm tồn, ghi room.activated', async () => {
    const { service, txQuery, record, releaseExpiredHolds } = setup(
      oldType,
      { rows: [room(false)] },
      {},
    );
    await expect(
      service.updateRoom(actor, 'r-1', { isActive: true }),
    ).resolves.toEqual(room(true));
    expect(releaseExpiredHolds).not.toHaveBeenCalled();
    expect(txQuery).toHaveBeenCalledTimes(3);
    expect(record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'room.activated' }),
    );
  });

  it.each([
    [{ isActive: true }, room(true)],
    [{ isActive: false }, room(false)],
    [{ code: '105' }, room(true)],
    [{ roomTypeId: TYPE_ID }, room(true)],
    [{ code: '105', roomTypeId: TYPE_ID, isActive: true }, room(true)],
  ])(
    'gửi %j trùng với hiện có thì trả nguyên, không ghi gì',
    async (input, current) => {
      const { service, txQuery, record } = setup(oldType, { rows: [current] });
      await expect(service.updateRoom(actor, 'r-1', input)).resolves.toEqual(
        current,
      );
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(record).not.toHaveBeenCalled();
    },
  );

  it('sửa mã: khoá dòng phòng FOR UPDATE, chỉ ghi cột mã, nhật ký cũ và mới, không kiểm tồn', async () => {
    const { service, txQuery, record, releaseExpiredHolds } = setup(
      oldType,
      { rows: [room(true)] },
      {},
    );
    await expect(
      service.updateRoom(actor, 'r-1', { code: '106' }),
    ).resolves.toEqual(room(true, { code: '106' }));
    expect(releaseExpiredHolds).not.toHaveBeenCalled();
    const sql = sqlOf(txQuery);
    expect(sql).toHaveLength(3);
    expect(sql[1]).toMatch(/FOR UPDATE$/);
    expect(sql[2]).toContain('UPDATE rooms SET code = $3 WHERE');
    expect(txQuery.mock.calls[2][1]).toEqual(['r-1', 'hotel-1', '106']);
    expect(record).toHaveBeenCalledTimes(1);
    expect(record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room.code_updated',
      target: { type: 'room', id: 'r-1' },
      details: { codeFrom: '105', codeTo: '106', roomTypeId: TYPE_ID },
    });
  });

  it('sửa mã trùng thì 409 room_code_taken, không ghi nhật ký', async () => {
    const { service, record } = setup(
      oldType,
      { rows: [room(true)] },
      duplicate('rooms_hotel_id_code_key'),
    );
    await expect(
      service.updateRoom(actor, 'r-1', { code: '106' }),
    ).rejects.toMatchObject({ response: { errorCode: 'room_code_taken' } });
    expect(record).not.toHaveBeenCalled();
  });

  it('đổi hạng: khoá cả hai hạng theo id, kiểm chưa có lượt, ghi hạng, kiểm tồn hạng cũ', async () => {
    const { service, txQuery, record, releaseExpiredHolds } = setup(
      types,
      { rows: [room(true)] },
      free,
      {},
      { rowCount: 0 },
    );
    await expect(
      service.updateRoom(actor, 'r-1', { roomTypeId: NEW_TYPE }),
    ).resolves.toEqual(room(true, { roomTypeId: NEW_TYPE }));
    expect(releaseExpiredHolds).toHaveBeenCalledWith('hotel-1');
    const sql = sqlOf(txQuery);
    expect(sql).toHaveLength(5);
    expect(txQuery.mock.calls[0][1]).toEqual(['r-1', 'hotel-1', NEW_TYPE]);
    expect(sql[1]).toMatch(/FOR UPDATE$/);
    expect(sql[2]).toMatch(/booking_rooms[\s\S]*room_locks/);
    expect(sql[3]).toContain('UPDATE rooms SET room_type_id = $3 WHERE');
    expect(sql.join()).not.toMatch(/(UPDATE|INSERT INTO) room_availability/);
    // Kiểm khách quá giờ với hạng cũ.
    expect(txQuery.mock.calls[4][1]).toEqual([TYPE_ID, 'hotel-1', 30]);
    expect(record).toHaveBeenCalledTimes(1);
    expect(record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'room.type_changed',
      target: { type: 'room', id: 'r-1' },
      details: {
        code: '105',
        roomTypeIdFrom: TYPE_ID,
        roomTypeIdTo: NEW_TYPE,
        roomTypeCodeFrom: 'STD',
        roomTypeCodeTo: 'VIP',
      },
    });
  });

  it('đổi hạng phòng đang ngừng: không cần kiểm tồn hạng cũ', async () => {
    const { service, txQuery } = setup(
      types,
      { rows: [room(false)] },
      free,
      {},
    );
    await service.updateRoom(actor, 'r-1', { roomTypeId: NEW_TYPE });
    expect(txQuery).toHaveBeenCalledTimes(4);
  });

  it('sửa mã, đổi hạng, ngừng cùng lúc: một câu UPDATE, ba dòng nhật ký', async () => {
    const { service, txQuery, record } = setup(
      types,
      { rows: [room(true)] },
      free,
      {},
      { rowCount: 0 },
    );
    await expect(
      service.updateRoom(actor, 'r-1', {
        code: '201',
        roomTypeId: NEW_TYPE,
        isActive: false,
      }),
    ).resolves.toEqual(room(false, { code: '201', roomTypeId: NEW_TYPE }));
    expect(sqlOf(txQuery)[3]).toContain(
      'UPDATE rooms SET code = $3, room_type_id = $4, is_active = $5 WHERE',
    );
    expect(
      record.mock.calls.map((c) => (c[1] as { action: string }).action),
    ).toEqual(['room.code_updated', 'room.type_changed', 'room.deactivated']);
  });

  it.each([
    ['đã có lượt ở', { used: true, locked: false }, 'room_has_stays'],
    ['đang khoá bán app', { used: false, locked: true }, 'room_locked'],
  ])('đổi hạng phòng %s thì 409, không ghi gì', async (_, flags, errorCode) => {
    const { service, txQuery, record } = setup(
      types,
      { rows: [room(true)] },
      { rows: [flags] },
    );
    await expect(
      service.updateRoom(actor, 'r-1', { roomTypeId: NEW_TYPE, code: '9' }),
    ).rejects.toMatchObject({ response: { errorCode } });
    expect(sqlOf(txQuery).join()).not.toContain('UPDATE rooms');
    expect(record).not.toHaveBeenCalled();
  });

  it('hạng đích không có hoặc của khách sạn khác thì 404 hạng phòng', async () => {
    const { service, txQuery, record } = setup(oldType, { rows: [room(true)] });
    const error: unknown = await service
      .updateRoom(actor, 'r-1', { roomTypeId: NEW_TYPE })
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(NotFoundException);
    expect((error as NotFoundException).message).toBe(
      'Không tìm thấy hạng phòng',
    );
    expect(txQuery).toHaveBeenCalledTimes(2);
    expect(record).not.toHaveBeenCalled();
  });

  it('hạng của phòng vừa bị người khác đổi trong lúc chờ khoá thì 409 room_changed', async () => {
    const { service, record } = setup(oldType, {
      rows: [room(true, { roomTypeId: NEW_TYPE })],
    });
    await expect(
      service.updateRoom(actor, 'r-1', { code: '9' }),
    ).rejects.toMatchObject({ response: { errorCode: 'room_changed' } });
    expect(record).not.toHaveBeenCalled();
  });

  it('phòng không có hoặc của khách sạn khác thì 404', async () => {
    const { service, txQuery, record } = setup({ rows: [] }, { rows: [] });
    await expect(service.updateRoom(actor, 'r-1', off)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(txQuery).toHaveBeenCalledTimes(2);
    expect(record).not.toHaveBeenCalled();
  });

  it.each([
    [
      'trigger báo phòng đang dùng',
      off,
      [broken('rooms_in_use')],
      'room_in_use',
    ],
    [
      'CHECK tồn phòng từ chối',
      off,
      [broken('room_availability_capacity')],
      'room_needed_for_bookings',
    ],
    [
      'kiểm lại thấy thiếu phòng',
      off,
      [{}, { rowCount: 1 }],
      'room_needed_for_bookings',
    ],
    [
      'trigger đổi hạng báo đã có lượt',
      { roomTypeId: NEW_TYPE },
      [free, broken('rooms_type_has_stays')],
      'room_has_stays',
    ],
    [
      'trigger đổi hạng báo đang khoá',
      { roomTypeId: NEW_TYPE },
      [free, broken('rooms_type_locked')],
      'room_locked',
    ],
    [
      'đổi hạng mà hạng cũ thiếu phòng',
      { roomTypeId: NEW_TYPE },
      [free, {}, { rowCount: 1 }],
      'room_needed_for_bookings',
    ],
  ])('%s thì 409, không ghi nhật ký', async (_, input, answers, errorCode) => {
    const { service, record } = setup(
      types,
      { rows: [room(true)] },
      ...answers,
    );
    const error: unknown = await service
      .updateRoom(actor, 'r-1', input)
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode,
    });
    expect(record).not.toHaveBeenCalled();
  });
});
