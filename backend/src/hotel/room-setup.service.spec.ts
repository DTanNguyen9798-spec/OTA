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

  it.each([
    {},
    { name: '   ' },
    { name: 'a'.repeat(101) },
    { name: 'VIP', code: 'VIP2' },
    { name: 'VIP', hotelId: 'hotel-2' },
  ])('từ chối %j', (body) => {
    expect(updateRoomTypeSchema.safeParse(body).success).toBe(false);
  });
});

describe('RoomSetupService.updateRoomType', () => {
  const before = { id: TYPE_ID, code: 'VIP', name: 'Cũ', sortOrder: 4 };

  it('khoá hạng của khách sạn mình, đổi tên, ghi nhật ký cũ và mới', async () => {
    const { service, txQuery, record, tx } = setup({ rows: [before] }, {});
    await expect(
      service.updateRoomType(actor, TYPE_ID, { name: 'Mới' }),
    ).resolves.toEqual({ ...before, name: 'Mới' });
    expect(txQuery.mock.calls).toEqual([
      [expect.stringContaining('FOR NO KEY UPDATE'), [TYPE_ID, 'hotel-1']],
      [
        expect.stringContaining('UPDATE room_types SET name = $3'),
        [TYPE_ID, 'hotel-1', 'Mới'],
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
  it('chỉ nhận isActive đúng kiểu', () => {
    expect(updateRoomSchema.parse({ isActive: false })).toEqual({
      isActive: false,
    });
  });

  it.each([
    {},
    { isActive: 'false' },
    { isActive: 0 },
    { isActive: null },
    { isActive: true, code: '105' },
    { isActive: true, hotelId: 'hotel-2' },
  ])('từ chối %j', (body) => {
    expect(updateRoomSchema.safeParse(body).success).toBe(false);
  });
});

describe('RoomSetupService.updateRoom', () => {
  const room = (isActive: boolean) => ({
    id: 'r-1',
    roomTypeId: TYPE_ID,
    code: '105',
    isActive,
  });
  const locked = { rowCount: 1 };
  const broken = (constraint: string) =>
    Object.assign(new pg.DatabaseError('check', 0, 'error'), {
      code: '23514',
      constraint,
    });
  const off = { isActive: false };

  it('ngừng: nhả chỗ giữ hết hạn, khoá hạng trước phòng, kiểm tồn rồi mới ghi nhật ký', async () => {
    const { service, txQuery, record, tx, releaseExpiredHolds } = setup(
      locked,
      { rows: [room(true)] },
      {},
      { rowCount: 0 },
    );
    await expect(service.updateRoom(actor, 'r-1', off)).resolves.toEqual(
      room(false),
    );
    expect(releaseExpiredHolds).toHaveBeenCalledWith('hotel-1');
    const sql = txQuery.mock.calls.map((call) => call[0] as string);
    expect(sql).toHaveLength(4);
    expect(sql[0]).toMatch(/FROM room_types[\s\S]*FOR NO KEY UPDATE/);
    expect(txQuery.mock.calls[0][1]).toEqual(['r-1', 'hotel-1']);
    expect(sql[1]).toMatch(/FROM rooms[\s\S]*FOR NO KEY UPDATE/);
    expect(sql[2]).toContain('UPDATE rooms SET is_active');
    // Tồn phòng do trigger tính, code chỉ đọc lại.
    expect(sql.join()).not.toMatch(/(UPDATE|INSERT INTO) room_availability/);
    expect(txQuery.mock.calls[3][1]).toEqual([TYPE_ID, 'r-1', 'hotel-1', 30]);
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
      locked,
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

  it.each([true, false])(
    'đang isActive=%s mà gửi lại y vậy thì trả nguyên, không ghi gì',
    async (isActive) => {
      const { service, txQuery, record } = setup(locked, {
        rows: [room(isActive)],
      });
      await expect(
        service.updateRoom(actor, 'r-1', { isActive }),
      ).resolves.toEqual(room(isActive));
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(record).not.toHaveBeenCalled();
    },
  );

  it('phòng không có hoặc của khách sạn khác thì 404', async () => {
    const { service, txQuery, record } = setup({ rowCount: 0 });
    await expect(service.updateRoom(actor, 'r-1', off)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it.each([
    ['trigger báo phòng đang dùng', [broken('rooms_in_use')], 'room_in_use'],
    [
      'CHECK tồn phòng từ chối',
      [broken('room_availability_capacity')],
      'room_needed_for_bookings',
    ],
    [
      'kiểm lại thấy thiếu phòng',
      [{}, { rowCount: 1 }],
      'room_needed_for_bookings',
    ],
  ])('%s thì 409, không ghi nhật ký', async (_, answers, errorCode) => {
    const { service, record } = setup(
      locked,
      { rows: [room(true)] },
      ...answers,
    );
    const error: unknown = await service
      .updateRoom(actor, 'r-1', off)
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode,
    });
    expect(record).not.toHaveBeenCalled();
  });
});
