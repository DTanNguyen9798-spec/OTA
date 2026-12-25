import { ConflictException, ForbiddenException } from '@nestjs/common';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffRole, StaffUser } from '../staff/staff.types.js';
import { roomCleanedSchema } from './booking.schemas.js';
import { RoomCleaningService, rushSql } from './room-cleaning.service.js';

const HOTEL = '11111111-1111-4111-8111-111111111111';
const ROOM = '22222222-2222-4222-8222-222222222222';
const STAY = '33333333-3333-4333-8333-333333333333';
const OTHER_STAY = '44444444-4444-4444-8444-444444444444';
const VACATED = new Date('2026-12-25T03:00:00Z');
const CLEANED = new Date('2026-12-25T03:20:00Z');

const actor = (role: StaffRole = 'receptionist'): StaffUser =>
  ({
    id: 'staff-1',
    hotelId: HOTEL,
    sessionId: 'session-1',
    role,
    permissions: [],
  }) as unknown as StaffUser;

/** Giả database: `updated` là số dòng UPDATE ăn, `state` là dòng đọc lại sau đó. */
function setup({
  role = 'receptionist' as StaffRole,
  roomKnown = true,
  updated = 1,
  state = { bookingRoomId: STAY } as { bookingRoomId: string } | null,
} = {}) {
  const query = vi.fn(async (sql: string) => {
    if (sql.includes('FOR SHARE')) return { rows: [], rowCount: 1 };
    if (sql.includes('staff_sessions')) {
      return { rows: [{ role, permissions: [] }], rowCount: 1 };
    }
    if (sql.startsWith('SELECT 1 FROM rooms')) {
      return { rows: [], rowCount: roomKnown ? 1 : 0 };
    }
    if (sql.startsWith('UPDATE room_cleaning')) {
      return { rows: [], rowCount: updated };
    }
    if (sql.includes('FROM room_cleaning')) {
      const rows = state
        ? [
            {
              roomId: ROOM,
              bookingRoomId: state.bookingRoomId,
              vacatedAt: VACATED,
              rush: false,
              cleanedAt: CLEANED,
              cleanedById: 'staff-1',
              cleanedByName: 'LT',
            },
          ]
        : [];
      return { rows, rowCount: rows.length };
    }
    throw new Error(`cau lenh la: ${sql}`);
  });
  const db = {
    transaction: vi.fn(async (work: (tx: unknown) => Promise<unknown>) =>
      work({ query }),
    ),
  } as unknown as DatabaseService;
  const record = vi.fn(async () => {});
  const audit = { record } as unknown as AuditService;
  const service = new RoomCleaningService(db, audit);
  const listener = vi.fn();
  service.onCleaned(listener);
  return { service, query, record, listener };
}

describe('RoomCleaningService.markCleaned', () => {
  it('lan dau bam: ghi nhat ky, bao quay khac, tra trang thai', async () => {
    const { service, record, listener } = setup();
    const state = await service.markCleaned(actor(), ROOM, STAY);
    expect(state).toEqual({
      roomId: ROOM,
      bookingRoomId: STAY,
      vacatedAt: VACATED,
      rush: false,
      cleanedAt: CLEANED,
      cleanedBy: { id: 'staff-1', displayName: 'LT' },
    });
    expect(record).toHaveBeenCalledTimes(1);
    expect(record.mock.calls[0]).toMatchObject([
      expect.anything(),
      {
        action: 'room.cleaned',
        target: { type: 'room', id: ROOM },
        details: { bookingRoomId: STAY, rush: false },
      },
    ]);
    expect(listener).toHaveBeenCalledWith(HOTEL);
  });

  it('bam lai (may khac da bam): thanh cong, khong ghi, khong bao lan hai', async () => {
    const { service, record, listener } = setup({ updated: 0 });
    await expect(
      service.markCleaned(actor(), ROOM, STAY),
    ).resolves.toMatchObject({
      cleanedAt: CLEANED,
    });
    expect(record).not.toHaveBeenCalled();
    expect(listener).not.toHaveBeenCalled();
  });

  it('man hinh cu (luot tra khac) hoac khong co gi cho don: 409', async () => {
    for (const state of [{ bookingRoomId: OTHER_STAY }, null]) {
      const { service, record } = setup({ updated: 0, state });
      await expect(
        service.markCleaned(actor(), ROOM, STAY),
      ).rejects.toBeInstanceOf(ConflictException);
      expect(record).not.toHaveBeenCalled();
    }
  });

  it('doc lai quyen trong transaction truoc moi viec khac: ke toan bi chan', async () => {
    const { service, query } = setup({ role: 'accountant' });
    await expect(
      service.markCleaned(actor(), ROOM, STAY),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(
      query.mock.calls.some(([sql]) => sql.startsWith('UPDATE room_cleaning')),
    ).toBe(false);
  });

  it('chi loc theo khach san cua nguoi dang nhap', async () => {
    const { service, query } = setup();
    await service.markCleaned(actor(), ROOM, STAY);
    const update = query.mock.calls.find(([sql]) =>
      sql.startsWith('UPDATE room_cleaning'),
    );
    expect(update?.[0]).toMatch(/hotel_id = \$2/);
    expect(update?.[0]).toMatch(/cleaned_at IS NULL/);
  });

  it('bao quay khac hong thi van tra ket qua', async () => {
    const { service } = setup();
    service.onCleaned(() => {
      throw new Error('mat ket noi');
    });
    await expect(
      service.markCleaned(actor(), ROOM, STAY),
    ).resolves.toBeDefined();
  });
});

describe('roomCleanedSchema', () => {
  it('chi nhan bookingRoomId la uuid', () => {
    expect(roomCleanedSchema.safeParse({ bookingRoomId: STAY }).success).toBe(
      true,
    );
    for (const body of [
      {},
      { bookingRoomId: 'x' },
      { bookingRoomId: STAY, roomId: ROOM },
    ]) {
      expect(roomCleanedSchema.safeParse(body).success).toBe(false);
    }
  });
});

describe('rushSql', () => {
  it('dung ten bang duoc truyen vao', () => {
    expect(rushSql('vb')).toContain('upper(vb.occupied)');
    expect(rushSql('vb')).not.toContain('br.');
  });
});
