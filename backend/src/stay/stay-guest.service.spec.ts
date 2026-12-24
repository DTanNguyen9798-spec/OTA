import {
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import type { AuthorizationService } from '@nestjs/authorization';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { STAY_GUEST_FIELDS } from './stay-guest.schemas.js';
import { PROFILE_HASH, StayGuestService } from './stay-guest.service.js';

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) =>
      Promise.resolve({ ...user, role: user.role ?? 'owner' }),
    );
});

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

const VISIBLE = { hotelAnonymous: false, guestAppAnonymous: false };

/**
 * Trả lần lượt: khoá dòng, hồ sơ, trạng thái lượt ở, (khách cũ: kênh của đơn, hai nút ẩn
 * danh), rồi các lệnh sau (ghi lần khai, đọc lại).
 */
function setup(
  declarationStatus: string,
  stay = { status: 'checked_in', current: true },
  flags = VISIBLE,
) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [{}] })
    .mockResolvedValueOnce({ rows: [guestRow(declarationStatus)] })
    .mockResolvedValueOnce({ rows: [stay] });
  if (!stay.current) {
    query
      .mockResolvedValueOnce({ rows: [{ channelCode: 'zalo' }] })
      .mockResolvedValueOnce({ rows: [flags] });
  }
  query.mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({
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
    // Lượt đã đóng thì đọc thêm kênh và hai nút ẩn danh.
    expect(query).toHaveBeenCalledTimes(status === 'reserved' ? 3 : 5);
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
      expect.objectContaining({ id: actor.id }),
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
    expect(query).toHaveBeenCalledTimes(5);
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu, don an danh: 404, khong ghi lan khai', async () => {
    const { service, query, record, authorize } = setup(
      'not_declared',
      { status: 'checked_out', current: false },
      { hotelAnonymous: true, guestAppAnonymous: false },
    );
    await expect(service.declare(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(5);
    expect(authorize).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });
});

describe('StayGuestService.replace', () => {
  /** Lần lượt: khoá dòng, hồ sơ, trạng thái lượt ở, (khách cũ: kênh, hai nút), cập nhật. */
  function setupReplace(current: boolean, flags = VISIBLE) {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [{}] })
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({
        rows: [{ status: current ? 'checked_in' : 'checked_out', current }],
      });
    if (!current) {
      query
        .mockResolvedValueOnce({ rows: [{ channelCode: 'zalo' }] })
        .mockResolvedValueOnce({ rows: [flags] });
    }
    query.mockResolvedValueOnce({
      rows: [{ ...guestRow('outdated'), address: '34 Đường Khác' }],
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

  const input = { ...guestRow('declared'), address: '34 Đường Khác' };

  it('khach cu, don an danh: 404, khong sua, khong ghi nhat ky', async () => {
    const { service, query, record, authorize } = setupReplace(false, {
      hotelAnonymous: true,
      guestAppAnonymous: false,
    });
    await expect(service.replace(actor, 'g1', input)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(5);
    for (const [sql] of query.mock.calls as [string][]) {
      expect(sql).not.toContain('UPDATE stay_guests');
    }
    expect(authorize).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });

  it('khach dang o, an danh bat: van sua duoc, khong doc cai dat an danh', async () => {
    const { service, query, record } = setupReplace(true);
    await service.replace(actor, 'g1', input);
    expect(query).toHaveBeenCalledTimes(4);
    expect(query.mock.calls[3][0]).toContain('UPDATE stay_guests');
    expect(record.mock.calls[0][1]).toMatchObject({
      action: 'stay_guest.updated',
    });
  });
});

describe('StayGuestService.list', () => {
  /** Lần lượt: trạng thái lượt ở, (khách cũ: kênh, hai nút), danh sách. */
  function setupList(current: boolean, flags = VISIBLE) {
    const query = vi.fn().mockResolvedValueOnce({
      rows: [{ status: current ? 'checked_in' : 'checked_out', current }],
    });
    if (!current) {
      query
        .mockResolvedValueOnce({ rows: [{ channelCode: 'direct' }] })
        .mockResolvedValueOnce({ rows: [flags] });
    }
    query.mockResolvedValueOnce({ rows: [guestRow('declared')] });
    const service = new StayGuestService(
      {
        transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
      } as unknown as DatabaseService,
      { record: vi.fn() } as unknown as AuditService,
      {
        authorize: vi.fn().mockResolvedValue(undefined),
      } as unknown as AuthorizationService,
    );
    return { service, query };
  }

  it('khach cu, don an danh: 404 nhu luot khong ton tai, khong doc ho so', async () => {
    const { service, query } = setupList(false, {
      hotelAnonymous: false,
      guestAppAnonymous: true,
    });
    const error = await service.list(actor, 'br1').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(NotFoundException);
    expect((error as NotFoundException).message).toBe('Không tìm thấy lượt ở');
    expect(query).toHaveBeenCalledTimes(3);
  });

  it('khach cu, an danh tat: tra id ho so', async () => {
    const { service } = setupList(false);
    const { guests } = await service.list(actor, 'br1');
    expect(guests.map((g) => g.id)).toEqual(['g1']);
  });

  it('khach dang o: tra id ho so, khong doc cai dat an danh', async () => {
    const { service, query } = setupList(true);
    const { guests } = await service.list(actor, 'br1');
    expect(guests.map((g) => g.id)).toEqual(['g1']);
    expect(query).toHaveBeenCalledTimes(2);
  });
});

describe('StayGuestService.create', () => {
  /** Lần lượt: khoá đơn, trạng thái lượt ở, (khách cũ: kênh, hai nút), thêm hồ sơ. */
  function setupCreate(current: boolean, flags = VISIBLE) {
    const query = vi.fn().mockResolvedValueOnce({ rows: [{}] });
    query.mockResolvedValueOnce({
      rows: [{ status: current ? 'checked_in' : 'checked_out', current }],
    });
    if (!current) {
      query
        .mockResolvedValueOnce({ rows: [{ channelCode: 'zalo' }] })
        .mockResolvedValueOnce({ rows: [flags] });
    }
    query.mockResolvedValueOnce({ rows: [guestRow('not_declared')] });
    const record = vi.fn().mockResolvedValue(undefined);
    const service = new StayGuestService(
      {
        transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
      } as unknown as DatabaseService,
      { record } as unknown as AuditService,
      {
        authorize: vi.fn().mockResolvedValue(undefined),
      } as unknown as AuthorizationService,
    );
    return { service, query, record };
  }

  const input = guestRow('not_declared');

  it('khach cu, don an danh: 404, khong them, khong ghi nhat ky', async () => {
    const { service, query, record } = setupCreate(false, {
      hotelAnonymous: true,
      guestAppAnonymous: false,
    });
    await expect(service.create(actor, 'br1', input)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(4);
    expect(record).not.toHaveBeenCalled();
  });

  it('khach cu, an danh tat: them duoc', async () => {
    const { service, record } = setupCreate(false);
    expect((await service.create(actor, 'br1', input)).id).toBe('g1');
    expect(record).toHaveBeenCalledOnce();
  });

  it('khach dang o: them duoc, khong doc cai dat an danh', async () => {
    const { service, query } = setupCreate(true);
    expect((await service.create(actor, 'br1', input)).id).toBe('g1');
    expect(query).toHaveBeenCalledTimes(3);
  });
});

describe('StayGuestService.view', () => {
  /** Lần lượt: hồ sơ, trạng thái lượt ở, kênh của đơn, hai nút ẩn danh. */
  function setupView(
    flags: { hotelAnonymous: boolean; guestAppAnonymous: boolean },
    channelCode = 'zalo',
    current = false,
  ) {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({
        rows: [{ status: current ? 'checked_in' : 'checked_out', current }],
      })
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

  it('khach dang o, an danh bat: van tra ho so, khong doc cai dat an danh', async () => {
    const { service, query, record } = setupView(
      { hotelAnonymous: true, guestAppAnonymous: true },
      'direct',
      true,
    );
    const result = await service.view(actor, 'g1');
    expect(result.profile.documentNumber).toBe('079090001234');
    expect(query).toHaveBeenCalledTimes(2);
    expect(record.mock.calls[0][1]).toMatchObject({
      action: 'stay_guest.viewed',
      details: { past: false },
    });
  });

  it('khach cu, an danh tat: tra ho so, ghi stay_guest.viewed', async () => {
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
    [
      'nut khach san bat',
      { hotelAnonymous: true, guestAppAnonymous: false },
      'zalo',
    ],
    [
      'don app Khach, nut app bat',
      { hotelAnonymous: false, guestAppAnonymous: true },
      'direct',
    ],
  ])(
    'khach cu, %s: 404 nhu ho so khong ton tai, khong tra ho so',
    async (_, flags, channel) => {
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
    },
  );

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

  it('le tan (khong co quyen khach cu) mo khach cu an danh: 404, khong phai 403', async () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({
        rows: [{ status: 'checked_out', current: false }],
      })
      .mockResolvedValueOnce({ rows: [{ channelCode: 'zalo' }] })
      .mockResolvedValueOnce({
        rows: [{ hotelAnonymous: true, guestAppAnonymous: false }],
      });
    const service = new StayGuestService(
      {
        transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
      } as unknown as DatabaseService,
      { record: vi.fn() } as unknown as AuditService,
      {
        authorize: vi.fn().mockRejectedValue(new Error('403')),
      } as unknown as AuthorizationService,
    );
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });

  it('khach cu, thieu dong cai dat an danh: coi nhu an, 404', async () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({
        rows: [{ status: 'checked_out', current: false }],
      })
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

/** Trả lần lượt: khoá dòng, đọc lượt ở và lần khai, trạng thái lượt ở (đang ở), xoá. */
function setupRemove(found = true, declared = false) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: found ? [{}] : [] })
    .mockResolvedValueOnce({ rows: [{ bookingRoomId: 'br1', declared }] })
    .mockResolvedValueOnce({ rows: [{ status: 'checked_in', current: true }] })
    .mockResolvedValueOnce({ rows: [{ id: 'g1' }], rowCount: 1 });
  const tx = { query };
  const transaction = vi.fn((work: (tx: unknown) => unknown) => work(tx));
  const db = { transaction } as unknown as DatabaseService;
  const record = vi.fn().mockResolvedValue(undefined);
  const authorize = vi.fn().mockResolvedValue(undefined);
  const service = new StayGuestService(
    db,
    { record } as unknown as AuditService,
    { authorize } as unknown as AuthorizationService,
  );
  return { service, transaction, tx, query, record, authorize };
}

describe('StayGuestService.remove', () => {
  const owner = { ...actor, role: 'owner' } as StaffUser;

  it('chu xoa: xoa cung va ghi nhat ky trong CUNG transaction, nhat ky khong co du lieu khach', async () => {
    const { service, transaction, tx, query, record, authorize } =
      setupRemove();
    await service.remove(owner, 'g1');

    expect(authorize).toHaveBeenCalledWith(
      expect.anything(),
      'deleteStayGuests',
      owner,
    );
    expect(transaction).toHaveBeenCalledTimes(1);
    const [lock, read, , del] = query.mock.calls as [string, unknown[]][];
    expect(lock[0]).toContain('FOR UPDATE');
    expect(lock[1]).toEqual(['g1', 'hotel-1']);
    expect(read[0]).toContain('stay_declarations');
    expect(del[0]).toContain('DELETE FROM stay_guests');
    expect(del[1]).toEqual(['g1', 'hotel-1']);
    // Nhật ký ghi bằng đúng transaction đã xoá, sau lệnh xoá.
    expect(record).toHaveBeenCalledTimes(1);
    expect(record.mock.calls[0][0]).toBe(tx);
    expect(record.mock.invocationCallOrder[0]).toBeGreaterThan(
      query.mock.invocationCallOrder[3],
    );
    expect(record).toHaveBeenCalledWith(tx, {
      hotelId: 'hotel-1',
      actorId: 'staff-1',
      action: 'stay_guest.deleted',
      target: { type: 'stay_guest', id: 'g1' },
      details: { bookingRoomId: 'br1' },
    });
    // Không đọc hồ sơ ra khi xoá: không có cột dữ liệu khách trong câu nào.
    for (const [sql] of query.mock.calls as [string][]) {
      for (const column of ['full_name', 'document_number', 'phone']) {
        expect(sql).not.toContain(column);
      }
    }
  });

  it('vai tro khac bi chan: khong mo transaction, khong xoa, khong ghi', async () => {
    const { service, transaction, query, record, authorize } = setupRemove();
    authorize.mockRejectedValueOnce(new Error('403'));
    await expect(service.remove(actor, 'g1')).rejects.toThrow('403');
    expect(transaction).not.toHaveBeenCalled();
    expect(query).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });

  it('ho so khong co hoac cua khach san khac: 404, khong xoa, khong ghi', async () => {
    const { service, query, record } = setupRemove(false);
    await expect(service.remove(owner, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(1);
    expect(record).not.toHaveBeenCalled();
  });

  it('ho so da danh dau khai: 409 stay_guest_declared, khong xoa, khong ghi', async () => {
    const { service, query, record } = setupRemove(true, true);
    const error = await service.remove(owner, 'g1').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(ConflictException);
    expect((error as ConflictException).getResponse()).toMatchObject({
      errorCode: 'stay_guest_declared',
    });
    expect(query).toHaveBeenCalledTimes(3);
    expect(record).not.toHaveBeenCalled();
  });

  it('ghi nhat ky loi thi loi noi ra transaction (xoa bi huy theo)', async () => {
    const { service, record } = setupRemove();
    record.mockRejectedValueOnce(new Error('audit down'));
    await expect(service.remove(owner, 'g1')).rejects.toThrow('audit down');
  });
});

/** Xem hồ sơ: đọc hồ sơ, trạng thái lượt ở, rồi (khách cũ) kênh của đơn và hai nút ẩn danh. */
function setupView(
  stay: { status: string; current: boolean },
  privacy = { hotelAnonymous: false, guestAppAnonymous: false },
  channelCode = 'walk_in',
) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [guestRow('declared')] })
    .mockResolvedValueOnce({ rows: [stay] })
    .mockResolvedValueOnce({ rows: [{ channelCode }] })
    .mockResolvedValueOnce({ rows: [privacy] });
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
    expect(query.mock.calls[2][1]).toEqual(['br1', 'hotel-1']);
  });
});

describe('StayGuestService an danh, cac ca con lai (cau 63, 64)', () => {
  const past = { status: 'checked_out', current: false };

  it('khong tim thay kenh cua don: 404, khong doc nut an danh', async () => {
    const { service, query, record } = setupView(past);
    query.mockReset();
    query
      .mockResolvedValueOnce({ rows: [guestRow('declared')] })
      .mockResolvedValueOnce({ rows: [past] })
      .mockResolvedValueOnce({ rows: [] });
    await expect(service.view(actor, 'g1')).rejects.toBeInstanceOf(
      NotFoundException,
    );
    expect(query).toHaveBeenCalledTimes(3);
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
    [{ channelCode: 'walk_in' }],
    [anonymous],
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
      [{}],
      [{ status: 'checked_out', current: false }],
      [{ channelCode: 'walk_in' }],
      [{ hotelAnonymous: true, guestAppAnonymous: true }],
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
      [{}],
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

describe('StayGuestService: quyen doi trong luc cho khoa', () => {
  const manager = { ...actor, role: 'manager' } as StaffUser;
  const owner = { ...actor, role: 'owner' } as StaffUser;
  const calls: [
    string,
    StaffUser,
    (s: StayGuestService) => Promise<unknown>,
  ][] = [
    ['them', manager, (s) => s.create(manager, 'br1', sameProfile())],
    ['sua', manager, (s) => s.replace(manager, 'g1', sameProfile())],
    ['xem', manager, (s) => s.view(manager, 'g1')],
    ['danh sach', manager, (s) => s.list(manager, 'br1')],
    ['xoa', owner, (s) => s.remove(owner, 'g1')],
    ['danh dau khai', manager, (s) => s.declare(manager, 'g1')],
  ];

  it.each(calls)('%s: vua bi ha vai tro thi 403', async (_name, who, run) => {
    vi.mocked(lockActor).mockResolvedValue({ ...who, role: 'accountant' });
    const { service, query, record } = setupWrite([]);
    await expect(run(service)).rejects.toBeInstanceOf(ForbiddenException);
    expect(lockActor).toHaveBeenCalledWith({ query }, who);
    expect(query).not.toHaveBeenCalled();
    expect(record).not.toHaveBeenCalled();
  });

  it.each(calls)('%s: phien vua bi thu hoi thi 401', async (_name, _w, run) => {
    vi.mocked(lockActor).mockRejectedValue(new UnauthorizedException());
    const { service, query } = setupWrite([]);
    await expect(run(service)).rejects.toBeInstanceOf(UnauthorizedException);
    expect(query).not.toHaveBeenCalled();
  });
});
