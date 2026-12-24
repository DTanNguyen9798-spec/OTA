import { ForbiddenException, NotFoundException } from '@nestjs/common';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { RoomTypeRate } from './room-rates.js';
import { RoomRatesService } from './room-rates.service.js';

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) =>
      Promise.resolve({ ...user, role: 'owner' }),
    );
});

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as StaffUser;
const RATE = {
  hourFirstHours: 2,
  hourFirstVnd: 150_000,
  hourExtraVnd: 50_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
};
const row = (rate: RoomTypeRate['rate']): RoomTypeRate => ({
  roomTypeId: 'rt-1',
  code: 'STANDARD',
  name: 'Standard',
  rate,
});

function setup(before: RoomTypeRate[]) {
  const txQuery = vi
    .fn()
    .mockResolvedValueOnce({ rowCount: before.length, rows: [] })
    .mockResolvedValueOnce({ rows: before })
    .mockResolvedValue({ rows: [] });
  const tx = { query: txQuery };
  const db = {
    transaction: vi.fn((work: (t: unknown) => unknown) => work(tx)),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const service = new RoomRatesService(db, {
    record,
  } as unknown as AuditService);
  return { service, txQuery, record, tx };
}

describe('RoomRatesService.remove', () => {
  it('xoa gia, tra rate null, ghi nhat ky gia cu', async () => {
    const { service, txQuery, record, tx } = setup([row(RATE)]);
    await expect(service.remove(actor, 'rt-1')).resolves.toEqual(row(null));

    // Khoa hang trong khach san cua nguoi goi, roi moi doc bang cau rieng.
    expect(txQuery.mock.calls[0][0]).toContain('FOR NO KEY UPDATE');
    expect(txQuery.mock.calls[0][1]).toEqual(['rt-1', 'hotel-1']);
    expect(txQuery.mock.calls[2][0]).toContain('DELETE FROM room_type_rates');
    expect(txQuery.mock.calls[2][1]).toEqual(['rt-1', 'hotel-1']);
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'hotel.room_rate_deleted',
      target: { type: 'room_type', id: 'rt-1' },
      details: {
        hourFirstHoursFrom: 2,
        hourFirstHoursTo: null,
        hourFirstVndFrom: 150_000,
        hourFirstVndTo: null,
        hourExtraVndFrom: 50_000,
        hourExtraVndTo: null,
        nightVndFrom: 300_000,
        nightVndTo: null,
        dayVndFrom: 450_000,
        dayVndTo: null,
      },
    });
  });

  it('hang chua co gia: khong xoa, khong ghi nhat ky', async () => {
    const { service, txQuery, record } = setup([row(null)]);
    await expect(service.remove(actor, 'rt-1')).resolves.toEqual(row(null));
    expect(txQuery).toHaveBeenCalledTimes(2);
    expect(record).not.toHaveBeenCalled();
  });

  it('hang khong co hoac cua khach san khac thi 404, khong ghi gi', async () => {
    const { service, txQuery, record } = setup([]);
    await expect(service.remove(actor, 'rt-x')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(txQuery).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });
});

describe('RoomRatesService: vua bi ha vai tro', () => {
  it.each([
    ['put', (s: RoomRatesService) => s.put(actor, 'rt-1', RATE)],
    ['remove', (s: RoomRatesService) => s.remove(actor, 'rt-1')],
  ])('%s: 403, chua cham gi', async (_name, run) => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'receptionist' });
    const { service, txQuery, record } = setup([row(RATE)]);
    await expect(run(service)).rejects.toBeInstanceOf(ForbiddenException);
    expect(txQuery).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });
});
