import { ConflictException, ForbiddenException } from '@nestjs/common';
import type { AuthorizationService } from '@nestjs/authorization';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import { STAY_GUEST_FIELDS } from './stay-guest.schemas.js';
import { PROFILE_HASH, StayGuestService } from './stay-guest.service.js';

const actor = { id: 'staff-1', hotelId: 'hotel-1' } as StaffUser;

const guestRow = (declarationStatus: string) => ({
  id: 'g1',
  bookingRoomId: 'br1',
  missingFields: ['phone'],
  declarationStatus,
  declaredAt: null,
  createdAt: new Date(0),
  updatedAt: new Date(0),
  fullName: 'Nguyễn Văn Khách',
  birthDate: '1990-05-17',
  gender: 'male',
  documentType: 'cccd',
  documentNumber: '079090001234',
  nationality: 'VN',
  address: '12 Đường Thử',
  phone: null,
});

/** Trả lần lượt: khoá dòng, hồ sơ, trạng thái lượt ở, rồi các lệnh sau (ghi lần khai, đọc lại). */
function setup(
  declarationStatus: string,
  stay = { status: 'checked_in', current: true },
) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [{}] })
    .mockResolvedValueOnce({ rows: [guestRow(declarationStatus)] })
    .mockResolvedValueOnce({ rows: [stay] })
    .mockResolvedValueOnce({ rows: [] })
    .mockResolvedValueOnce({
      rows: [{ ...guestRow('declared'), declaredAt: new Date(1) }],
    });
  const db = {
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const authorize = vi.fn().mockResolvedValue(undefined);
  const service = new StayGuestService(
    db,
    { record } as unknown as AuditService,
    { authorize } as unknown as AuthorizationService,
  );
  return { service, query, record, authorize };
}

describe('StayGuestService.declare', () => {
  it('chua khai: ghi mot lan khai trong khach san nguoi goi, nhat ky khong co du lieu khach', async () => {
    const { service, query, record } = setup('not_declared');
    const result = await service.declare(actor, 'g1');

    // Khoá dòng bằng câu riêng trước khi đọc trạng thái khai (chống bấm hai lần cùng lúc).
    const [lock, read] = query.mock.calls as [string, unknown[]][];
    expect(lock[0]).toContain('FOR UPDATE');
    expect(lock[1]).toEqual(['g1', 'hotel-1']);
    expect(read[0]).not.toContain('FOR UPDATE');
    const insert = query.mock.calls[3] as [string, unknown[]];
    expect(insert[0]).toContain('INSERT INTO stay_declarations');
    expect(insert[1]).toEqual(['g1', 'hotel-1', 'staff-1']);
    expect(record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'stay_guest.declared',
      target: { type: 'stay_guest', id: 'g1' },
      details: { again: false, missingFields: 1, past: false },
    });
    const logged = JSON.stringify(record.mock.calls);
    for (const secret of ['Khách', '079090001234', '1990-05-17', 'Đường']) {
      expect(logged).not.toContain(secret);
    }
    // Trả bản tóm tắt, không có hồ sơ.
    expect(result).toMatchObject({ id: 'g1', declarationStatus: 'declared' });
    expect(result).not.toHaveProperty('profile');
    expect(result).not.toHaveProperty('fullName');
  });

  it('ho so doi sau lan khai: khai lai, nhat ky ghi again', async () => {
    const { service, record } = setup('outdated');
    await service.declare(actor, 'g1');
    expect(record.mock.calls[0][1]).toMatchObject({
      details: { again: true },
    });
  });

  it('da khai, ho so chua doi: khong ghi gi', async () => {
    const { service, query, record } = setup('declared');
    const result = await service.declare(actor, 'g1');
    expect(query).toHaveBeenCalledTimes(3);
    expect(record).not.toHaveBeenCalled();
    expect(result).toMatchObject({ declarationStatus: 'declared' });
  });

  it.each([
    ['reserved', 'stay_not_checked_in'],
    ['cancelled', 'stay_not_open'],
    ['no_show', 'stay_not_open'],
  ])('luot %s thi 409 %s', async (status, errorCode) => {
    const { service, query, record } = setup('not_declared', {
      status,
      current: status === 'reserved',
    });
    const error = await service.declare(actor, 'g1').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode,
    });
    expect(query).toHaveBeenCalledTimes(3);
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu: kiem them quyen xem khach cu truoc khi ghi', async () => {
    const { service, authorize, record } = setup('not_declared', {
      status: 'checked_out',
      current: false,
    });
    await service.declare(actor, 'g1');
    expect(authorize).toHaveBeenCalledWith(
      expect.anything(),
      'viewPastGuestDocuments',
      actor,
    );
    expect(record.mock.calls[0][1]).toMatchObject({ details: { past: true } });
  });

  it('khong co quyen khach cu thi khong ghi lan khai', async () => {
    const { service, authorize, query, record } = setup('not_declared', {
      status: 'checked_out',
      current: false,
    });
    authorize.mockRejectedValueOnce(new Error('403'));
    await expect(service.declare(actor, 'g1')).rejects.toThrow('403');
    expect(query).toHaveBeenCalledTimes(3);
    expect(record).not.toHaveBeenCalled();
  });
});

/** Xem (không khoá dòng): hồ sơ, trạng thái lượt ở, rồi (khách cũ) nút ẩn danh. */
function setupView(
  stay: { status: string; current: boolean },
  privacy: unknown[] = [{ hotelAnonymous: false, guestAppAnonymous: false }],
) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [guestRow('declared')] })
    .mockResolvedValueOnce({ rows: [stay] })
    .mockResolvedValueOnce({ rows: privacy });
  const db = {
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const authorize = vi.fn().mockResolvedValue(undefined);
  const service = new StayGuestService(
    db,
    { record } as unknown as AuditService,
    { authorize } as unknown as AuthorizationService,
  );
  return { service, query, record };
}

describe('StayGuestService.view va an danh', () => {
  const anonymousOn = [{ hotelAnonymous: true, guestAppAnonymous: false }];

  it('khach dang o: an danh bat van xem duoc, khong doc nut an danh', async () => {
    const { service, query, record } = setupView(
      { status: 'checked_in', current: true },
      anonymousOn,
    );
    const result = await service.view(actor, 'g1');
    expect(result.profile.fullName).toBe('Nguyễn Văn Khách');
    expect(query).toHaveBeenCalledTimes(2);
    expect(record).toHaveBeenCalledTimes(1);
  });

  it('khach cu, an danh bat: 403 guest_anonymous, khong tra ho so, khong ghi xem', async () => {
    const { service, query, record } = setupView(
      { status: 'checked_out', current: false },
      anonymousOn,
    );
    const error = await service.view(actor, 'g1').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ForbiddenException);
    const body = (error as ForbiddenException).getResponse();
    expect(body).toMatchObject({ errorCode: 'guest_anonymous' });
    for (const secret of ['Văn Khách', '079090001234']) {
      expect(JSON.stringify(body)).not.toContain(secret);
    }
    expect(query.mock.calls[2][1]).toEqual(['hotel-1']);
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu, thieu dong cai dat: coi nhu dang an danh', async () => {
    const { service } = setupView({ status: 'checked_out', current: false }, []);
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      ForbiddenException,
    );
  });

  it('khach cu, an danh tat: xem duoc, nhat ky past', async () => {
    const { service, record } = setupView({
      status: 'checked_out',
      current: false,
    });
    const result = await service.view(actor, 'g1');
    expect(result.profile.documentNumber).toBe('079090001234');
    expect(record.mock.calls[0][1]).toMatchObject({ details: { past: true } });
  });

  it('sua ho so khach cu khi an danh bat: 403, khong UPDATE', async () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [{}] })
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({ rows: [{ status: 'checked_out', current: false }] })
      .mockResolvedValueOnce({ rows: anonymousOn });
    const db = {
      transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
    } as unknown as DatabaseService;
    const service = new StayGuestService(
      db,
      { record: vi.fn() } as unknown as AuditService,
      { authorize: vi.fn() } as unknown as AuthorizationService,
    );
    const input = { ...guestRow('declared'), fullName: 'Khác' } as never;
    await expect(
      service.replace(actor, 'g1', input),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(query).toHaveBeenCalledTimes(4);
  });
});

describe('PROFILE_HASH', () => {
  it('bam moi truong theo dung thu tu, ngay sinh dang chu', () => {
    let last = -1;
    for (const column of [
      'g.full_name',
      `to_char(g.birth_date, 'YYYY-MM-DD')`,
      'g.gender',
      'g.document_type',
      'g.document_number',
      'g.nationality',
      'g.address',
      'g.phone',
    ]) {
      const at = PROFILE_HASH.indexOf(column);
      expect(at).toBeGreaterThan(last);
      last = at;
    }
    expect(STAY_GUEST_FIELDS).toHaveLength(8);
  });
});
