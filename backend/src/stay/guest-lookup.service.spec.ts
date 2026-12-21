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
  current: true,
});

const pastRow = (i: number) => ({ ...row(i), current: false });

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
    ]);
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
  });

  describe('an danh bat, khach cu (cau 63, 64)', () => {
    it('SQL loai khop giay to, dien thoai cua khach cu theo hai nut', async () => {
      const { service, txQuery } = setup([], {
        hotelAnonymous: false,
        guestAppAnonymous: true,
      });
      await service.search(actor, '0901234567');
      const [sql, params] = txQuery.mock.calls[0] as [string, unknown[]];
      expect(sql).toContain("$7::boolean AND gb.channel_code = 'direct'");
      expect(sql).toContain("cur.status IN ('reserved', 'checked_in')");
      expect(params.slice(5)).toEqual([false, true]);
    });

    it('khach cu chi khop giay to: bo ca dong, khong lo matchedBy, stayGuestIds', async () => {
      const { service, record } = setup([pastRow(1)]);
      const result = await service.search(actor, '079090001234');
      expect(result.results).toEqual([]);
      expect(record.mock.calls[0][1]).toMatchObject({
        details: { results: 0 },
      });
    });

    it('khach cu khop ca biet danh: chi con nickname, khong co stayGuestIds', async () => {
      const { service } = setup([
        { ...pastRow(1), matchedBy: ['document', 'nickname'] },
      ]);
      const { results } = await service.search(actor, 'Gau Truc');
      expect(results[0]).toMatchObject({
        matchedBy: ['nickname'],
        stayGuestIds: [],
        guestFullName: null,
      });
    });

    it('khach dang o: giu nguyen matchedBy va stayGuestIds', async () => {
      const { service } = setup([row(1)]);
      const { results } = await service.search(actor, '079090001234');
      expect(results[0]).toMatchObject({
        matchedBy: ['document'],
        stayGuestIds: ['g1'],
      });
    });

    it('an danh tat: khach cu van khop giay to', async () => {
      const { service } = setup([pastRow(1)], {
        hotelAnonymous: false,
        guestAppAnonymous: false,
      });
      const { results } = await service.search(actor, '079090001234');
      expect(results[0]).toMatchObject({ stayGuestIds: ['g1'] });
    });
  });
});
