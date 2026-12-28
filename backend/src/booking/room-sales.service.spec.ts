import {
  BadRequestException,
  ForbiddenException,
  NotFoundException,
} from '@nestjs/common';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { RoomSalesService } from './room-sales.service.js';
import { lockRoomTypesForSale } from './sale-limits.js';

vi.mock('./sale-limits.js', () => ({ lockRoomTypesForSale: vi.fn() }));

beforeEach(() => vi.mocked(lockRoomTypesForSale).mockClear());

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) =>
      Promise.resolve({ ...user, role: 'owner' }),
    );
});

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as unknown as StaffUser;
const ROOM = 'room-1';
const TYPE = 'type-1';
const capInput = {
  roomTypeId: TYPE,
  startsAt: new Date('2026-12-20T01:00:00Z'),
  endsAt: new Date('2026-12-20T15:00:00Z'),
  rooms: 3,
};

type Reply = { rows: unknown[]; rowCount?: number };

function setup(replies: Reply[]) {
  const query = vi.fn();
  for (const r of replies) query.mockResolvedValueOnce(r);
  const tx = { query };
  const db = {
    query: vi.fn(),
    transaction: vi.fn((fn: (t: unknown) => unknown) => fn(tx)),
  };
  const audit = { record: vi.fn() };
  const service = new RoomSalesService(db as never, audit as never);
  return { service, db, audit, query };
}

describe('RoomSalesService khoá phòng', () => {
  it('lock: phòng không thuộc khách sạn thì 404, không ghi gì', async () => {
    const { service, audit, query } = setup([{ rows: [] }]);
    await expect(service.lock(actor, ROOM)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(1);
    expect(query.mock.calls[0][1]).toEqual([ROOM, actor.hotelId]);
    expect(audit.record).not.toHaveBeenCalled();
    expect(lockRoomTypesForSale).not.toHaveBeenCalled();
  });

  it('lock: khoá mới thì ghi nhật ký room.locked', async () => {
    const { service, audit } = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 1 },
      { rows: [{ roomId: ROOM, locked: true }] },
    ]);
    const view = await service.lock(actor, ROOM);
    expect(lockRoomTypesForSale).toHaveBeenCalledWith(expect.anything(), [
      TYPE,
    ]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'room.locked', actorId: actor.id }),
    );
    expect(view).toMatchObject({ roomId: ROOM, locked: true });
  });

  it('lock: đã khoá rồi thì không ghi nhật ký', async () => {
    const { service, audit } = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 0 },
      { rows: [{ roomId: ROOM, locked: true }] },
    ]);
    await service.lock(actor, ROOM);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('lock: hạng của phòng vừa đổi trong lúc chờ khoá thì 409 room_changed, không ghi gì', async () => {
    const { service, audit, query } = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [], rowCount: 0 },
    ]);
    await expect(service.lock(actor, ROOM)).rejects.toMatchObject({
      response: { errorCode: 'room_changed' },
    });
    expect(query.mock.calls[1][1]).toEqual([ROOM, TYPE]);
    expect(query).toHaveBeenCalledTimes(2);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('unlock: phòng lạ thì 404', async () => {
    const { service, audit } = setup([{ rows: [] }]);
    await expect(service.unlock(actor, ROOM)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('unlock: đang khoá thì ghi room.unlocked, không khoá thì im lặng', async () => {
    const locked = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [{ lockedAt: new Date('2026-12-20T01:00:00Z') }] },
      { rows: [{ roomId: ROOM, locked: false }] },
    ]);
    await locked.service.unlock(actor, ROOM);
    expect(locked.audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'room.unlocked' }),
    );

    const free = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [] },
      { rows: [{ roomId: ROOM, locked: false }] },
    ]);
    await free.service.unlock(actor, ROOM);
    expect(free.audit.record).not.toHaveBeenCalled();
  });

  it('listLocks: lọc theo khách sạn của người gọi', async () => {
    const { service, db } = setup([]);
    db.query.mockResolvedValue([]);
    await service.listLocks('hotel-9');
    expect(db.query.mock.calls[0][1]).toEqual(['hotel-9']);
  });
});

describe('RoomSalesService số phòng mở bán', () => {
  it('setCap: hạng không thuộc khách sạn thì 404, không khoá hạng, không ghi', async () => {
    const { service, audit, query } = setup([{ rows: [] }]);
    await expect(service.setCap(actor, capInput)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query.mock.calls[0][1]).toEqual([TYPE, actor.hotelId]);
    expect(lockRoomTypesForSale).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('setCap: mốc cuối đã qua thì 400 và không ghi nhật ký', async () => {
    const { service, audit } = setup([
      { rows: [{ '?column?': 1 }] },
      { rows: [] },
    ]);
    await expect(service.setCap(actor, capInput)).rejects.toBeInstanceOf(
      BadRequestException,
    );
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('setCap: thành công thì ghi nhật ký và trả dòng vừa thêm', async () => {
    const { service, audit, query } = setup([
      { rows: [{ '?column?': 1 }] },
      { rows: [{ id: '7' }] },
      { rows: [{ id: '7', rooms: 3 }] },
    ]);
    const view = await service.setCap(actor, capInput);
    expect(lockRoomTypesForSale).toHaveBeenCalledWith(expect.anything(), [
      TYPE,
    ]);
    expect(query.mock.calls[1][1]).toEqual([
      actor.hotelId,
      TYPE,
      capInput.startsAt,
      capInput.endsAt,
      3,
      actor.id,
    ]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        action: 'room_type.sale_cap_set',
        details: expect.objectContaining({ rooms: 3 }),
      }),
    );
    expect(view).toMatchObject({ id: '7', rooms: 3 });
  });

  it('listCaps: hạng chưa nhập thì latest null', async () => {
    const { service, db } = setup([]);
    db.query
      .mockResolvedValueOnce([
        { today: '2026-12-21', timezone: 'Asia/Ho_Chi_Minh' },
      ])
      .mockResolvedValueOnce([
        {
          roomTypeId: TYPE,
          code: 'A',
          name: 'Hạng A',
          id: null,
          enteredToday: false,
        },
      ]);
    const out = await service.listCaps(actor.hotelId);
    expect(out.today).toBe('2026-12-21');
    expect(out.types).toEqual([
      {
        roomTypeId: TYPE,
        code: 'A',
        name: 'Hạng A',
        latest: null,
        enteredToday: false,
      },
    ]);
  });
});

describe('RoomSalesService: vừa bị hạ vai trò', () => {
  it.each([
    ['lock', (s: RoomSalesService) => s.lock(actor, ROOM)],
    ['unlock', (s: RoomSalesService) => s.unlock(actor, ROOM)],
    ['setCap', (s: RoomSalesService) => s.setCap(actor, capInput)],
  ])('%s: 403, chưa chạm gì', async (_name, run) => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'accountant' });
    const { service, audit, query } = setup([]);
    await expect(run(service)).rejects.toBeInstanceOf(ForbiddenException);
    expect(query).not.toHaveBeenCalled();
    expect(lockRoomTypesForSale).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('RoomSalesService hoàn tác khoá', () => {
  const LOCKED_AT = new Date('2026-12-28T02:00:00.123Z');

  it('lock: khoá mới báo created, khoá sẵn có báo không', async () => {
    const created = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 1 },
      { rows: [{ roomId: ROOM, locked: true }] },
    ]);
    expect(await created.service.lock(actor, ROOM)).toMatchObject({
      created: true,
    });
    const again = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 0 },
      { rows: [{ roomId: ROOM, locked: true }] },
    ]);
    expect(await again.service.lock(actor, ROOM)).toMatchObject({
      created: false,
    });
  });

  it('undo: đúng khoá của mình thì xoá và ghi nhật ký có undo', async () => {
    const { service, audit, query } = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 1 },
      { rows: [{ roomId: ROOM, locked: false }] },
    ]);
    await service.undoLock(actor, ROOM, LOCKED_AT);
    const [sql, params] = query.mock.calls[2];
    expect(sql).toContain('locked_by = $2');
    expect(sql).toContain("date_trunc('milliseconds', locked_at)");
    expect(params).toEqual([ROOM, actor.id, LOCKED_AT]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        action: 'room.unlocked',
        details: expect.objectContaining({ undo: true }),
      }),
    );
  });

  it('undo: khoá đã đổi hoặc của người khác thì 409, không ghi nhật ký', async () => {
    const { service, audit } = setup([
      { rows: [{ code: 'P101', roomTypeId: TYPE }] },
      { rows: [{}], rowCount: 1 },
      { rows: [], rowCount: 0 },
    ]);
    await expect(
      service.undoLock(actor, ROOM, LOCKED_AT),
    ).rejects.toMatchObject({
      status: 409,
    });
    expect(audit.record).not.toHaveBeenCalled();
  });
});
