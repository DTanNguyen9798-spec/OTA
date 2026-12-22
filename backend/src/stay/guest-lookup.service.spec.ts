import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import { GUEST_LOOKUP_LIMIT } from './guest-lookup.schemas.js';
import { GuestLookupService } from './guest-lookup.service.js';

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as StaffUser;

const row = (i: number, channelCode = 'zalo') => ({
  bookingId: `b${i}`,
  bookingCode: `C${i}`,
  channelCode,
  guestNickname: null,
  guestFullName: null,
  stayGuestName: 'Nguyễn Văn Khách',
  lastStayAt: new Date(0),
  roomCode: '102',
  matchedBy: ['document'],
  stayGuestIds: [`g${i}`],
});

function setup(
  rows: ReturnType<typeof row>[],
  flags = { hotelAnonymous: true, guestAppAnonymous: true },
) {
  const txQuery = vi.fn().mockResolvedValue({ rows });
  const db = {
    query: vi.fn().mockResolvedValue([flags]),
    transaction: vi.fn((work: (tx: unknown) => unknown) =>
      work({ query: txQuery }),
    ),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const service = new GuestLookupService(db, {
    record,
  } as unknown as AuditService);
  return { service, txQuery, record };
}

describe('GuestLookupService', () => {
  it('chi trong khach san cua nguoi goi, hoi them mot dong de biet con nua', async () => {
    const { service, txQuery } = setup([]);
    await service.search(actor, '079090001234');
    const params = txQuery.mock.calls[0][1] as unknown[];
    expect(params).toEqual([
      'hotel-1',
      '079090001234',
      '079090001234',
      '079090001234',
      GUEST_LOOKUP_LIMIT + 1,
      true,
      true,
      'direct',
    ]);
  });

  // Lọc khách cũ nằm trong SQL; hành vi thật (đang ở, đã trả, bật/tắt) kiểm ở e2e.
  it.each([
    [false, false],
    [true, false],
    [false, true],
  ])('truyen dung hai nut an danh vao SQL: %s, %s', async (hotel, guestApp) => {
    const { service, txQuery } = setup([], {
      hotelAnonymous: hotel,
      guestAppAnonymous: guestApp,
    });
    await service.search(actor, '079090001234');
    const params = txQuery.mock.calls[0][1] as unknown[];
    expect(params.slice(5)).toEqual([hotel, guestApp, 'direct']);
  });

  it('nhieu hon gioi han: cat bot, bao truncated', async () => {
    const rows = Array.from({ length: GUEST_LOOKUP_LIMIT + 1 }, (_, i) =>
      row(i),
    );
    const { service, record } = setup(rows);
    const result = await service.search(actor, 'Gau Truc');
    expect(result.results).toHaveLength(GUEST_LOOKUP_LIMIT);
    expect(result.truncated).toBe(true);
    expect(record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'guest_lookup.searched',
      details: {
        kinds: 'nickname',
        results: GUEST_LOOKUP_LIMIT,
        truncated: true,
      },
    });
  });

  it('an danh bat thi khong co ho ten; nhat ky khong chua chuoi da go', async () => {
    const { service, record } = setup([row(1)]);
    const result = await service.search(actor, '0901234567');
    expect(result.results[0]).toMatchObject({
      guestFullName: null,
      guestAnonymous: true,
    });
    expect(result.results[0]).not.toHaveProperty('stayGuestName');
    expect(JSON.stringify(record.mock.calls)).not.toContain('0901234567');
  });

  it('don app Khach: nut khach san tat nhung nut app con bat thi van an', async () => {
    const { service } = setup([row(1, 'direct'), row(2, 'zalo')], {
      hotelAnonymous: false,
      guestAppAnonymous: true,
    });
    const { results } = await service.search(actor, 'Gau Truc');
    expect(results.map((r) => r.guestFullName)).toEqual([
      null,
      'Nguyễn Văn Khách',
    ]);
    // Don an danh: khong co ho so luu tru de mo; don thuong van co.
    expect(results.map((r) => r.stayGuestIds)).toEqual([[], ['g2']]);
  });

  it('an danh bat: chi con ma don, biet danh; khong lo id ho so', async () => {
    const { service } = setup([row(1)]);
    const [hit] = (await service.search(actor, '079090001234')).results;
    expect(hit.stayGuestIds).toEqual([]);
    expect(hit.bookingCode).toBe('C1');
    expect(JSON.stringify(hit)).not.toContain('g1');
  });

  it('an danh tat ca hai nut: tra du stayGuestIds nhu cu', async () => {
    const { service } = setup([row(1, 'direct')], {
      hotelAnonymous: false,
      guestAppAnonymous: false,
    });
    const [hit] = (await service.search(actor, '079090001234')).results;
    expect(hit).toMatchObject({
      guestFullName: 'Nguyễn Văn Khách',
      guestAnonymous: false,
      stayGuestIds: ['g1'],
    });
  });
});
