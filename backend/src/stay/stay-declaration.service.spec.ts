import type { AuthorizationService } from '@nestjs/authorization';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import { PENDING_DECLARATION_LIMIT } from './stay-declaration.schemas.js';
import {
  StayDeclarationService,
  type PendingStay,
} from './stay-declaration.service.js';
import {
  DECLARATION_STATUS,
  DECLARED_AT,
  MISSING,
  PROFILE_HASH,
} from './stay-guest.service.js';

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as StaffUser;

const stay = (i: number): PendingStay => ({
  bookingRoomId: `br${i}`,
  bookingCode: `B${i}`,
  roomCode: `P${i}`,
  checkedInAt: new Date(0),
  checkedOutAt: null,
  guestCount: 1,
  guests: [
    {
      id: `g${i}`,
      position: 1,
      missingFields: [],
      declarationStatus: 'outdated',
      declaredAt: '1970-01-01T00:00:00Z',
      updatedAt: '1970-01-01T00:00:00Z',
    },
  ],
});

function setup(rows: PendingStay[] = []) {
  const query = vi.fn().mockResolvedValue(rows);
  const authorize = vi.fn().mockResolvedValue(undefined);
  const service = new StayDeclarationService(
    { query } as unknown as DatabaseService,
    { authorize } as unknown as AuthorizationService,
  );
  return { service, query, authorize };
}

const sqlOf = (query: ReturnType<typeof vi.fn>) =>
  (query.mock.calls[0] as [string, unknown[]])[0];
const paramsOf = (query: ReturnType<typeof vi.fn>) =>
  (query.mock.calls[0] as [string, unknown[]])[1];

describe('StayDeclarationService.pending', () => {
  it('mac dinh current: khong kiem quyen khach cu, chi luot dang o trong khach san nguoi goi', async () => {
    const { service, query, authorize } = setup();
    await service.pending(actor, {});
    expect(authorize).not.toHaveBeenCalled();
    expect(paramsOf(query)).toEqual([
      'hotel-1',
      'checked_in',
      PENDING_DECLARATION_LIMIT + 1,
      false,
      false,
    ]);
    // Khách đang ở không xét ẩn danh: không đọc hai nút.
    expect(query).toHaveBeenCalledTimes(1);
    expect(sqlOf(query)).toContain('ORDER BY h.checked_in_at, h.id');
  });

  it('past: kiem quyen xem khach cu truoc khi doc, luot da tra phong, moi nhat truoc', async () => {
    const { service, query, authorize } = setup();
    query.mockResolvedValueOnce([
      { hotelAnonymous: false, guestAppAnonymous: true },
    ]);
    await service.pending(actor, { scope: 'past' });
    expect(authorize).toHaveBeenCalledWith(
      expect.anything(),
      'viewPastGuestDocuments',
      actor,
    );
    expect(authorize.mock.invocationCallOrder[0]).toBeLessThan(
      query.mock.invocationCallOrder[0],
    );
    // Lần đọc đầu là hai nút ẩn danh, lần hai là danh sách.
    const [sql, params] = query.mock.calls[1] as [string, unknown[]];
    expect(params).toEqual([
      'hotel-1',
      'checked_out',
      PENDING_DECLARATION_LIMIT + 1,
      false,
      true,
    ]);
    expect(sql).toContain('ORDER BY h.checked_out_at DESC, h.id');
  });

  it('past: khong doc duoc cai dat thi coi nhu dang an danh', async () => {
    const { service, query } = setup();
    await service.pending(actor, { scope: 'past' });
    const [, params] = query.mock.calls[1] as [string, unknown[]];
    expect(params.slice(3)).toEqual([true, true]);
  });

  it('past khong co quyen: khong doc database', async () => {
    const { service, query, authorize } = setup();
    authorize.mockRejectedValueOnce(new Error('403'));
    await expect(service.pending(actor, { scope: 'past' })).rejects.toThrow(
      '403',
    );
    expect(query).not.toHaveBeenCalled();
  });

  it('trang thai khai tinh bang hash ho so: not_declared/outdated vao danh sach, declared bi loai', async () => {
    const { service, query } = setup();
    await service.pending(actor, {});
    const sql = sqlOf(query);
    // Dùng chung biểu thức trạng thái với StayGuestService (so hash lần khai cuối).
    expect(sql).toContain(DECLARATION_STATUS);
    expect(DECLARATION_STATUS).toContain(PROFILE_HASH);
    expect(DECLARATION_STATUS).toContain("'not_declared'");
    expect(DECLARATION_STATUS).toContain("'outdated'");
    expect(sql).toContain(MISSING);
    expect(sql).toContain(DECLARED_AT);
    // Chỉ người chưa khai hoặc hồ sơ đổi sau lần khai; lượt chưa nhập ai cũng hiện.
    expect(sql.match(/x\.status <> 'declared'/g)).toHaveLength(2);
    expect(sql).toContain(
      'WHERE NOT EXISTS (SELECT 1 FROM guests x WHERE x.head_id = h.id)',
    );
    // Hồ sơ lọc theo khách sạn người gọi, cả chuỗi chuyển phòng.
    expect(sql).toContain('g.hotel_id = $1');
    expect(sql).toContain('br.hotel_id = $1');
    expect(sql).toContain('n.moved_from_id = br.id');
  });

  it('khong tra du lieu khach, khong ghi nhat ky (service khong co audit)', async () => {
    const { service, query } = setup([stay(1)]);
    const result = await service.pending(actor, {});
    const sql = sqlOf(query);
    // Chỉ chọn ra cột không phải dữ liệu khách.
    const select = sql.slice(sql.lastIndexOf('SELECT h.id'));
    for (const column of [
      'full_name',
      'document_number',
      'birth_date',
      'phone',
      'address',
    ]) {
      expect(select).not.toContain(column);
    }
    expect(sql).not.toMatch(/\b(INSERT|UPDATE|DELETE)\b/i);
    expect(query).toHaveBeenCalledTimes(1);
    expect(result).toEqual({ stays: [stay(1)], truncated: false });
  });

  it('dung gioi han: khong truncated', async () => {
    const rows = Array.from({ length: PENDING_DECLARATION_LIMIT }, (_, i) =>
      stay(i),
    );
    const { service } = setup(rows);
    const result = await service.pending(actor, {});
    expect(result.stays).toHaveLength(PENDING_DECLARATION_LIMIT);
    expect(result.truncated).toBe(false);
  });

  it('qua gioi han: cat bot va bao truncated', async () => {
    const rows = Array.from({ length: PENDING_DECLARATION_LIMIT + 1 }, (_, i) =>
      stay(i),
    );
    const { service } = setup(rows);
    const result = await service.pending(actor, { scope: 'current' });
    expect(result.stays).toHaveLength(PENDING_DECLARATION_LIMIT);
    expect(result.stays.at(-1)).toEqual(stay(PENDING_DECLARATION_LIMIT - 1));
    expect(result.truncated).toBe(true);
  });
});
