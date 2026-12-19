import { ConflictException, NotFoundException } from '@nestjs/common';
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

describe('StayGuestService.view', () => {
  /** Lần lượt: hồ sơ, trạng thái lượt ở, kênh của đơn, hai nút ẩn danh. */
  function setupView(
    flags: { hotelAnonymous: boolean; guestAppAnonymous: boolean },
    channelCode = 'zalo',
  ) {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({ rows: [{ status: 'checked_in', current: true }] })
      .mockResolvedValueOnce({ rows: [{ channelCode }] })
      .mockResolvedValueOnce({ rows: [flags] });
    const db = {
      transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
    } as unknown as DatabaseService;
    const record = vi.fn().mockResolvedValue(undefined);
    const service = new StayGuestService(
      db,
      { record } as unknown as AuditService,
      {
        authorize: vi.fn().mockResolvedValue(undefined),
      } as unknown as AuthorizationService,
    );
    return { service, query, record };
  }

  it('an danh tat: tra ho so, ghi stay_guest.viewed', async () => {
    const { service, query, record } = setupView({
      hotelAnonymous: false,
      guestAppAnonymous: true,
    });
    const result = await service.view(actor, 'g1');
    expect(result.profile.documentNumber).toBe('079090001234');
    expect(query.mock.calls[2][1]).toEqual(['br1', 'hotel-1']);
    expect(record.mock.calls[0][1]).toMatchObject({
      action: 'stay_guest.viewed',
    });
  });

  it.each([
    ['nut khach san bat', { hotelAnonymous: true, guestAppAnonymous: false }, 'zalo'],
    ['don app Khach, nut app bat', { hotelAnonymous: false, guestAppAnonymous: true }, 'direct'],
  ])('%s: 404 nhu ho so khong ton tai, khong tra ho so', async (_, flags, channel) => {
    const { service, record } = setupView(flags, channel);
    const error = await service.view(actor, 'g1').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(NotFoundException);
    const body = (error as NotFoundException).getResponse();
    // Giống hệt lỗi khi id không có trong khách sạn.
    const missing = await missingView().catch((e: unknown) => e);
    expect(body).toEqual((missing as NotFoundException).getResponse());
    for (const secret of ['Khách', '079090001234', '1990-05-17', 'anonym']) {
      expect(JSON.stringify(body)).not.toContain(secret);
    }
    expect(record).not.toHaveBeenCalled();
  });

  /** Id không có trong khách sạn người gọi. */
  function missingView() {
    const query = vi.fn().mockResolvedValueOnce({ rows: [] });
    return new StayGuestService(
      {
        transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
      } as unknown as DatabaseService,
      { record: vi.fn() } as unknown as AuditService,
      { authorize: vi.fn() } as unknown as AuthorizationService,
    ).view(actor, 'g1');
  }

  it('thieu dong cai dat an danh: coi nhu an, 404', async () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({ rows: [{ status: 'checked_in', current: true }] })
      .mockResolvedValueOnce({ rows: [{ channelCode: 'zalo' }] })
      .mockResolvedValueOnce({ rows: [] });
    const service = new StayGuestService(
      {
        transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
      } as unknown as DatabaseService,
      { record: vi.fn() } as unknown as AuditService,
      { authorize: vi.fn() } as unknown as AuthorizationService,
    );
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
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
