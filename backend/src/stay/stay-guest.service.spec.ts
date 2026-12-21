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

/** Xem hồ sơ: đọc hồ sơ, trạng thái lượt ở, rồi (khách cũ) hai nút ẩn danh và kênh của đơn. */
function setupView(
  stay: { status: string; current: boolean },
  privacy = { hotelAnonymous: false, guestAppAnonymous: false },
  channelCode = 'walk_in',
) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [guestRow('declared')] })
    .mockResolvedValueOnce({ rows: [stay] })
    .mockResolvedValueOnce({ rows: [privacy] })
    .mockResolvedValueOnce({ rows: [{ channelCode }] });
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

describe('StayGuestService.view khi an danh (cau 63, 64)', () => {
  const past = { status: 'checked_out', current: false };
  const anonymous = { hotelAnonymous: true, guestAppAnonymous: false };

  it('khach dang o: an danh bat van xem duoc, khong doc nut an danh', async () => {
    const { service, query, record } = setupView(
      { status: 'checked_in', current: true },
      anonymous,
    );
    const result = await service.view(actor, 'g1');
    expect(result.profile.documentNumber).toBe('079090001234');
    expect(query).toHaveBeenCalledTimes(2);
    expect(record).toHaveBeenCalledOnce();
  });

  it('khach cu, khach san bat an danh: 404, khong ghi nhat ky xem', async () => {
    const { service, record } = setupView(past, anonymous);
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu, don app Khach va nut app Khach bat: 404', async () => {
    const { service } = setupView(
      past,
      { hotelAnonymous: false, guestAppAnonymous: true },
      'direct',
    );
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });

  it('khach cu, an danh tat: xem duoc, kenh doc trong khach san nguoi goi', async () => {
    const { service, query } = setupView(past);
    const result = await service.view(actor, 'g1');
    expect(result.profile.fullName).toBe('Nguyễn Văn Khách');
    expect(query.mock.calls[3][1]).toEqual(['br1', 'hotel-1']);
  });
});

describe('StayGuestService an danh, cac ca con lai (cau 63, 64)', () => {
  const past = { status: 'checked_out', current: false };

  it('khong tim thay kenh cua don: 404', async () => {
    const { service, query, record } = setupView(past);
    query.mockReset();
    query
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({ rows: [past] })
      .mockResolvedValueOnce({
        rows: [{ hotelAnonymous: false, guestAppAnonymous: false }],
      })
      .mockResolvedValueOnce({ rows: [] });
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(record).not.toHaveBeenCalled();
  });

  it('don khong phai direct, chi nut app Khach bat: khach cu van xem duoc', async () => {
    const { service } = setupView(
      past,
      { hotelAnonymous: false, guestAppAnonymous: true },
      'walk_in',
    );
    const result = await service.view(actor, 'g1');
    expect(result.profile.documentNumber).toBe('079090001234');
  });
});

/** Sửa hoặc thêm hồ sơ: các lệnh trả lần lượt theo `results`. */
function setupWrite(results: unknown[][]) {
  const query = vi.fn();
  for (const rows of results) query.mockResolvedValueOnce({ rows });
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

const sameProfile = () => {
  const { fullName, birthDate, gender, documentType, documentNumber } =
    guestRow('declared');
  return {
    fullName,
    birthDate,
    gender,
    documentType,
    documentNumber,
    nationality: 'VN',
    address: '12 Đường Thử',
  } as never;
};

describe('StayGuestService.replace khi an danh (cau 63, 64)', () => {
  const past = { status: 'checked_out', current: false };
  const anonymous = { hotelAnonymous: true, guestAppAnonymous: false };
  const pastAnonymous = () => [
    [{}],
    [guestRow('declared')],
    [past],
    [anonymous],
    [{ channelCode: 'walk_in' }],
    [guestRow('declared')],
  ];

  it('khach cu, gui lai dung ho so: 404, khong tra ho so', async () => {
    const { service, query, record } = setupWrite(pastAnonymous());
    await expect(
      service.replace(actor, 'g1', sameProfile()),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(query).toHaveBeenCalledTimes(5);
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu, co doi: 404, khong UPDATE, khong ghi nhat ky', async () => {
    const { service, query, record } = setupWrite(pastAnonymous());
    await expect(
      service.replace(actor, 'g1', {
        ...(sameProfile() as object),
        phone: '0901234567',
      } as never),
    ).rejects.toBeInstanceOf(NotFoundException);
    for (const [sql] of query.mock.calls as [string][]) {
      expect(sql).not.toContain('UPDATE stay_guests');
    }
    expect(record).not.toHaveBeenCalled();
  });
});

describe('StayGuestService.create khi an danh (cau 63, 64)', () => {
  it('khach cu: 404 nhu khong co luot, khong INSERT, khong ghi nhat ky', async () => {
    const { service, query, record } = setupWrite([
      [{ status: 'checked_out', current: false }],
      [{ hotelAnonymous: true, guestAppAnonymous: true }],
      [{ channelCode: 'walk_in' }],
      [guestRow('not_declared')],
    ]);
    const error = await service
      .create(actor, 'br1', sameProfile())
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(NotFoundException);
    expect((error as NotFoundException).message).toBe('Không tìm thấy lượt ở');
    for (const [sql] of query.mock.calls as [string][]) {
      expect(sql).not.toContain('INSERT');
    }
    expect(record).not.toHaveBeenCalled();
  });

  it('khach dang o: an danh bat van them duoc', async () => {
    const { service, record } = setupWrite([
      [{ status: 'checked_in', current: true }],
      [guestRow('not_declared')],
    ]);
    const result = await service.create(actor, 'br1', sameProfile());
    expect(result.id).toBe('g1');
    expect(record).toHaveBeenCalledOnce();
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
