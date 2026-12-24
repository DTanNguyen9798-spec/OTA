import { ForbiddenException, UnauthorizedException } from '@nestjs/common';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { GUEST_LOOKUP_LIMIT } from './guest-lookup.schemas.js';
import { GuestLookupService } from './guest-lookup.service.js';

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
  currentMatchedBy: ['document'],
});

const pastRow = (i: number) => ({
  ...row(i),
  currentMatchedBy: [] as string[],
});

function setup(
  rows: ReturnType<typeof row>[],
  flags = { hotelAnonymous: true, guestAppAnonymous: true },
) {
  // Câu đầu đọc hai nút ẩn danh, câu sau mới tra.
  const txQuery = vi
    .fn()
    .mockResolvedValue({ rows })
    .mockResolvedValueOnce({ rows: [flags] });
  const db = {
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
  it('vua bi ha vai tro thi 403, phien vua bi thu hoi thi 401: khong doc, khong ghi', async () => {
    const { service, txQuery, record } = setup([]);
    vi.mocked(lockActor).mockImplementationOnce((_tx, user) =>
      Promise.resolve({ ...user, role: 'receptionist' }),
    );
    await expect(service.search(actor, 'Gau Truc')).rejects.toBeInstanceOf(
      ForbiddenException,
    );
    vi.mocked(lockActor).mockRejectedValueOnce(new UnauthorizedException());
    await expect(service.search(actor, 'Gau Truc')).rejects.toBeInstanceOf(
      UnauthorizedException,
    );
    expect(txQuery).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });

  it('chi trong khach san cua nguoi goi, hoi them mot dong de biet con nua', async () => {
    const { service, txQuery } = setup([]);
    await service.search(actor, '079090001234');
    const params = txQuery.mock.calls[1][1] as unknown[];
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
    const params = txQuery.mock.calls[1][1] as unknown[];
    expect(params.slice(5)).toEqual([hotel, guestApp]);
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

  describe('an danh bat, khach cu (cau 63, 64)', () => {
    it('SQL loai khop giay to, dien thoai cua khach cu theo hai nut', async () => {
      const { service, txQuery } = setup([], {
        hotelAnonymous: false,
        guestAppAnonymous: true,
      });
      await service.search(actor, '0901234567');
      const [sql, params] = txQuery.mock.calls[1] as [string, unknown[]];
      expect(sql).toContain("$7::boolean AND channel_code = 'direct'");
      expect(sql).toContain("fwd.status IN ('reserved', 'checked_in')");
      expect(params.slice(5)).toEqual([false, true]);
    });

    it('xet tung phong theo chuoi moved_from_id, khong xet ca don', async () => {
      const { service, txQuery } = setup([]);
      await service.search(actor, '0901234567');
      const sql = txQuery.mock.calls[1][0] as string;
      // Lượt cuối chuỗi tính từ phòng của hồ sơ, không phải bất kỳ phòng nào của đơn.
      expect(sql).toContain('SELECT br.id AS id, br.status AS status');
      expect(sql).toContain('JOIN fwd ON n.moved_from_id = fwd.id');
      expect(sql).toContain('nx.moved_from_id = fwd.id');
      expect(sql).not.toContain('cur.booking_id');
    });

    it('ma phong, gio nhan lay theo chuoi phong khop (uu tien dang o), khong theo ca don', async () => {
      const { service, txQuery } = setup([]);
      await service.search(actor, '0901234567');
      const sql = txQuery.mock.calls[1][0] as string;
      // Chuỗi từ phòng của hồ sơ khớp, đi theo moved_from_id, cùng khách sạn.
      expect(sql).toContain(
        'SELECT booking_room_id AS id, CASE WHEN cur THEN 0 ELSE 1 END AS prio',
      );
      expect(sql).toContain(
        'JOIN hit_chain c ON n.moved_from_id = c.id AND n.hotel_id = $1',
      );
      // Chọn lượt: chuỗi đang ở, rồi chuỗi đã trả, rồi (chỉ biệt danh) phòng khác của đơn.
      expect(sql).toMatch(
        /ORDER BY COALESCE\(\s*\(SELECT min\(c\.prio\) FROM hit_chain c WHERE c\.id = br\.id\), 2\),\s*1 DESC/,
      );
    });

    it('don hai phong: tra roomCode, lastStayAt cua dong SQL (phong dang o), khong doi', async () => {
      const at = new Date('2026-12-20T10:00:00Z');
      const { service } = setup([
        {
          ...row(1),
          roomCode: '202',
          lastStayAt: at,
          currentMatchedBy: ['document'],
        },
      ]);
      const [hit] = (await service.search(actor, '079090001234')).results;
      expect(hit).toMatchObject({ roomCode: '202', lastStayAt: at });
    });

    it('don hai phong: phong 1 da tra, phong 2 dang o; chi con loai khop cua phong 2', async () => {
      const { service } = setup([
        {
          ...row(1),
          matchedBy: ['document', 'phone'],
          stayGuestIds: ['g-phong1', 'g-phong2'],
          // Phòng 1 khớp giấy tờ (đã trả), phòng 2 khớp điện thoại (đang ở).
          currentMatchedBy: ['phone'],
        },
      ]);
      const { results } = await service.search(actor, '0901234567');
      expect(results[0]).toMatchObject({
        matchedBy: ['phone'],
        stayGuestIds: [],
        guestFullName: null,
      });
      expect(JSON.stringify(results)).not.toContain('g-phong');
    });

    it('don hai phong deu da tra: bo ca dong', async () => {
      const { service } = setup([
        {
          ...pastRow(1),
          stayGuestIds: ['g-phong1', 'g-phong2'],
        },
      ]);
      const { results } = await service.search(actor, '079090001234');
      expect(results).toEqual([]);
    });

    it('don hai phong, an danh tat: tra ca hai ho so', async () => {
      const { service } = setup(
        [
          {
            ...row(1),
            matchedBy: ['document', 'phone'],
            stayGuestIds: ['g-phong1', 'g-phong2'],
            currentMatchedBy: ['phone'],
          },
        ],
        { hotelAnonymous: false, guestAppAnonymous: false },
      );
      const { results } = await service.search(actor, '0901234567');
      expect(results[0]).toMatchObject({
        matchedBy: ['document', 'phone'],
        stayGuestIds: ['g-phong1', 'g-phong2'],
      });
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

    it('khach dang o: giu nguyen matchedBy, khong tra id ho so', async () => {
      const { service } = setup([row(1)]);
      const { results } = await service.search(actor, '079090001234');
      expect(results[0]).toMatchObject({
        matchedBy: ['document'],
        stayGuestIds: [],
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
