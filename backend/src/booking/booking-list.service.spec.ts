import { NotFoundException } from '@nestjs/common';
import { describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import type { GuestPrivacyFlags } from '../privacy/guest-privacy.js';
import { BookingListService } from './booking-list.service.js';
import type { BookingList } from './booking.schemas.js';
import type { BookingService } from './booking.service.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
const B1 = '00000000-0000-4000-8000-0000000000b1';
const B2 = '00000000-0000-4000-8000-0000000000b2';
const STAFF = '00000000-0000-4000-8000-0000000000c1';
const FULL_NAME = 'Nguyen Van A';
const NICKNAME = 'Be Na';

function bookingRow(over: Record<string, unknown> = {}) {
  return {
    bookingId: B1,
    code: '7K4M2P',
    channelCode: 'walk_in',
    channelName: 'Khach vang lai',
    channelIsMessaging: false,
    externalCode: null,
    guestNickname: NICKNAME,
    guestFullName: FULL_NAME,
    checkinCode: null,
    quotedPriceVnd: null,
    nonRefundable: false,
    confirmedAt: new Date('2026-12-18T04:00:00Z'),
    status: 'confirmed',
    holdExpiresAt: null,
    createdAt: new Date('2026-12-18T03:59:00Z'),
    ackStatus: null,
    ackWaitingSince: null,
    ackAt: null,
    ackStaffId: null,
    ackStaffName: null,
    ...over,
  };
}

function stayRow(bookingId: string, id: string) {
  return {
    bookingId,
    bookingRoomId: id,
    roomTypeId: 't1',
    roomTypeCode: 'DOI',
    roomId: null,
    roomCode: null,
    movedFromId: null,
    stayType: 'hour',
    status: 'reserved',
    startsAt: new Date('2026-12-18T05:00:00Z'),
    endsAt: new Date('2026-12-18T07:00:00Z'),
    checkedInAt: null,
    checkedOutAt: null,
  };
}

interface Data {
  /** null: không có dòng cài đặt ẩn danh. */
  privacy: GuestPrivacyFlags | null;
  bookings: object[];
  stays: object[];
  rooms?: object[];
}

function service(data: Data) {
  const order: string[] = [];
  const query = vi.fn((sql: string, params: unknown[] = []) => {
    order.push(sql);
    if (sql.includes('platform_settings')) {
      return Promise.resolve(data.privacy ? [data.privacy] : []);
    }
    if (sql.includes('br.booking_id = ANY')) return Promise.resolve(data.stays);
    if (sql.includes('FROM rooms r')) return Promise.resolve(data.rooms ?? []);
    if (sql.includes('WHERE b.id = $1 AND b.hotel_id = $2')) {
      // Giả database: chỉ trả đơn khớp cả id và khách sạn (mặc định là HOTEL).
      return Promise.resolve(
        (data.bookings as { bookingId: string; hotelId?: string }[])
          .filter(
            (b) =>
              b.bookingId === params[0] && (b.hotelId ?? HOTEL) === params[1],
          )
          .map(({ hotelId: _hotelId, ...row }) => row),
      );
    }
    return Promise.resolve(data.bookings);
  });
  const releaseExpiredHolds = vi.fn(() => {
    order.push('release');
    return Promise.resolve();
  });
  const svc = new BookingListService(
    { query } as unknown as DatabaseService,
    { releaseExpiredHolds } as unknown as BookingService,
  );
  return { svc, query, releaseExpiredHolds, order };
}

const VISIBLE: GuestPrivacyFlags = {
  hotelAnonymous: false,
  guestAppAnonymous: false,
};

const FILTER: BookingList = {
  from: new Date('2026-12-18T00:00:00Z'),
  to: new Date('2026-12-19T00:00:00Z'),
  unsettled: false,
  awaitingAck: false,
  limit: 50,
} as BookingList;

function listCall(query: ReturnType<typeof service>['query']) {
  const call = query.mock.calls.find(([sql]) =>
    (sql as string).includes('CROSS JOIN LATERAL'),
  );
  if (!call) throw new Error('khong thay cau truy van danh sach');
  return {
    sql: call[0] as string,
    params: (call as unknown[])[1] as unknown[],
  };
}

describe('BookingListService.bookings: loc va phan trang theo khach san', () => {
  it('chi lay don cua khach san dang dang nhap va truyen dung bo loc', async () => {
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [],
      stays: [],
    });
    const filter = {
      ...FILTER,
      status: 'confirmed',
      unsettled: true,
      awaitingAck: true,
      limit: 20,
      after: B2,
    } as BookingList;
    await svc.bookings(HOTEL, filter);

    const { sql, params } = listCall(query);
    expect(sql).toMatch(/WHERE b\.hotel_id = \$1/);
    // Trang kế chỉ dựa vào đơn của chính khách sạn này.
    expect(sql).toMatch(/br\.booking_id = \$5::uuid AND br\.hotel_id = \$1/);
    expect(sql).toMatch(/ORDER BY f\.first_start, b\.id\s+LIMIT \$6/);
    expect(sql).toContain("k.status = 'waiting'");
    expect(params).toEqual([
      HOTEL,
      filter.from,
      filter.to,
      'confirmed',
      B2,
      20,
    ]);
  });

  it('bo loc trong thi khong ghep dieu kien vao SQL', async () => {
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [],
      stays: [],
    });
    await svc.bookings(HOTEL, {
      unsettled: false,
      awaitingAck: true,
      limit: 50,
    } as BookingList);
    const { sql, params } = listCall(query);
    expect(sql).not.toContain('b.id IN');
    expect(sql).not.toContain('b.status =');
    expect(sql).toContain("k.status = 'waiting'");
    expect(params).toEqual([HOTEL, 50]);
  });

  it('nha giu cho het han cua dung khach san truoc khi doc danh sach', async () => {
    const { svc, releaseExpiredHolds, order } = service({
      privacy: VISIBLE,
      bookings: [],
      stays: [],
    });
    await svc.bookings(HOTEL, FILTER);
    expect(releaseExpiredHolds).toHaveBeenCalledWith(HOTEL);
    expect(order[0]).toBe('release');
  });

  it('khong co don thi khong truy van luot o', async () => {
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [],
      stays: [],
    });
    expect(await svc.bookings(HOTEL, FILTER)).toEqual([]);
    expect(
      query.mock.calls.some(([sql]) => (sql as string).includes('= ANY')),
    ).toBe(false);
  });

  it('gom luot o theo don, giu thu tu, doi gia sang so va dung ack', async () => {
    const waitingSince = new Date('2026-12-18T04:00:00Z');
    const ackAt = new Date('2026-12-18T04:00:30Z');
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [
        bookingRow({
          quotedPriceVnd: '250000',
          ackStatus: 'acknowledged',
          ackWaitingSince: waitingSince,
          ackAt,
          ackStaffId: STAFF,
          ackStaffName: 'Le tan 1',
        }),
        bookingRow({
          bookingId: B2,
          code: '9Q8W7E',
          ackStatus: 'waiting',
          ackWaitingSince: waitingSince,
        }),
      ],
      stays: [stayRow(B2, 's3'), stayRow(B1, 's1'), stayRow(B1, 's2')],
    });
    const [first, second] = await svc.bookings(HOTEL, FILTER);

    expect(first.bookingId).toBe(B1);
    expect(first.quotedPriceVnd).toBe(250000);
    expect(first.stays.map((s) => s.bookingRoomId)).toEqual(['s1', 's2']);
    expect(first.stays[0]).not.toHaveProperty('bookingId');
    expect(first.ack).toEqual({
      status: 'acknowledged',
      waitingSince,
      acknowledgedAt: ackAt,
      acknowledgedBy: { id: STAFF, displayName: 'Le tan 1' },
    });
    expect(first).not.toHaveProperty('ackStatus');

    expect(second.stays.map((s) => s.bookingRoomId)).toEqual(['s3']);
    expect(second.quotedPriceVnd).toBeNull();
    expect(second.ack?.acknowledgedBy).toBeNull();

    const staysCall = query.mock.calls.find(([sql]) =>
      (sql as string).includes('= ANY'),
    );
    expect((staysCall as unknown[])[1]).toEqual([[B1, B2]]);
  });

  it('luot o kem khoang chiem phong database da ghi (gom phut don) cho so do theo gio', async () => {
    const occupiedFrom = new Date('2026-12-18T04:50:00Z');
    const occupiedUntil = new Date('2026-12-18T07:15:00Z');
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [bookingRow()],
      stays: [{ ...stayRow(B1, 's1'), occupiedFrom, occupiedUntil }],
    });
    const [view] = await svc.bookings(HOTEL, FILTER);
    expect(view.stays[0]).toMatchObject({ occupiedFrom, occupiedUntil });

    // Đọc đúng cột trigger tính (cột mà ràng buộc chống trùng dùng), không tự tính lại.
    const staysSql = query.mock.calls.find(([sql]) =>
      (sql as string).includes('= ANY'),
    )?.[0] as string;
    expect(staysSql).toContain('lower(br.occupied) AS "occupiedFrom"');
    expect(staysSql).toContain('upper(br.occupied) AS "occupiedUntil"');
    // Chỉ đọc.
    expect(staysSql).not.toMatch(/\b(UPDATE|INSERT|DELETE)\b/i);
  });

  it('don khong co dong cho nhan thi ack la null', async () => {
    const { svc } = service({
      privacy: VISIBLE,
      bookings: [bookingRow()],
      stays: [],
    });
    const [view] = await svc.bookings(HOTEL, FILTER);
    expect(view.ack).toBeNull();
    expect(view.stays).toEqual([]);
  });
});

describe('BookingListService: an danh khach', () => {
  it('ca hai nut tat thi thay ho ten', async () => {
    const { svc } = service({
      privacy: VISIBLE,
      bookings: [bookingRow({ channelCode: 'direct' })],
      stays: [],
    });
    const [view] = await svc.bookings(HOTEL, FILTER);
    expect(view.guestFullName).toBe(FULL_NAME);
    expect(view.guestAnonymous).toBe(false);
  });

  it('khach san bat an danh thi bo ho ten, giu biet danh', async () => {
    const { svc } = service({
      privacy: { hotelAnonymous: true, guestAppAnonymous: false },
      bookings: [bookingRow()],
      stays: [],
    });
    const [view] = await svc.bookings(HOTEL, FILTER);
    expect(view.guestFullName).toBeNull();
    expect(view.guestNickname).toBe(NICKNAME);
    expect(view.guestAnonymous).toBe(true);
    expect(JSON.stringify(view)).not.toContain(FULL_NAME);
  });

  it('nut app Khach chi an don kenh direct', async () => {
    const { svc } = service({
      privacy: { hotelAnonymous: false, guestAppAnonymous: true },
      bookings: [
        bookingRow({ channelCode: 'direct' }),
        bookingRow({ bookingId: B2, channelCode: 'walk_in' }),
      ],
      stays: [],
    });
    const [direct, walkIn] = await svc.bookings(HOTEL, FILTER);
    expect(direct.guestFullName).toBeNull();
    expect(direct.guestAnonymous).toBe(true);
    expect(walkIn.guestFullName).toBe(FULL_NAME);
  });

  it('thieu dong cai dat thi coi nhu dang an danh', async () => {
    const { svc } = service({
      privacy: null,
      bookings: [bookingRow()],
      stays: [],
    });
    const [view] = await svc.bookings(HOTEL, FILTER);
    expect(view.guestFullName).toBeNull();
    expect(view.guestAnonymous).toBe(true);
  });
});

describe('BookingListService.booking: mot don', () => {
  it('loc theo ca id don va khach san', async () => {
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [bookingRow()],
      stays: [stayRow(B1, 's1')],
    });
    const view = await svc.booking(HOTEL, B1);
    expect(view.bookingId).toBe(B1);
    expect(view.stays).toHaveLength(1);
    const call = query.mock.calls.find(([sql]) =>
      (sql as string).includes('WHERE b.id = $1 AND b.hotel_id = $2'),
    );
    expect((call as unknown[])[1]).toEqual([B1, HOTEL]);
  });

  it('don cua khach san khac thi bao khong tim thay', async () => {
    const OTHER_HOTEL = '00000000-0000-4000-8000-0000000000a2';
    const { svc, query } = service({
      privacy: VISIBLE,
      bookings: [bookingRow({ bookingId: B2, hotelId: OTHER_HOTEL })],
      stays: [stayRow(B2, 's9')],
    });
    await expect(svc.booking(HOTEL, B2)).rejects.toBeInstanceOf(
      NotFoundException,
    );
    const call = query.mock.calls.find(([sql]) =>
      (sql as string).includes('WHERE b.id = $1 AND b.hotel_id = $2'),
    );
    expect((call as unknown[])[1]).toEqual([B2, HOTEL]);
    // Khách sạn chủ đơn vẫn đọc được: mock thật sự lọc theo hotel_id.
    await expect(svc.booking(OTHER_HOTEL, B2)).resolves.toMatchObject({
      bookingId: B2,
    });
  });
});

describe('BookingListService.rooms: so do phong', () => {
  const base = {
    roomTypeId: 't1',
    roomTypeCode: 'DOI',
    isActive: true,
    channelCode: 'walk_in',
    guestNickname: NICKNAME,
    guestFullName: FULL_NAME,
    stayType: 'hour',
    startsAt: new Date('2026-12-18T05:00:00Z'),
    endsAt: new Date('2026-12-18T07:00:00Z'),
    checkedInAt: null,
    bookingId: B1,
    bookingCode: '7K4M2P',
    bookingRoomId: 's1',
  };

  it('tinh trang thai phong va an ho ten theo nut an danh', async () => {
    const { svc, query } = service({
      privacy: { hotelAnonymous: true, guestAppAnonymous: false },
      bookings: [],
      stays: [],
      rooms: [
        { ...base, roomId: 'r1', code: '101', stayStatus: null },
        {
          ...base,
          roomId: 'r2',
          code: '102',
          isActive: false,
          stayStatus: null,
        },
        {
          ...base,
          roomId: 'r3',
          code: '103',
          stayStatus: 'checked_in',
          started: true,
          ended: false,
        },
        {
          ...base,
          roomId: 'r4',
          code: '104',
          stayStatus: 'checked_in',
          started: true,
          ended: true,
        },
        {
          ...base,
          roomId: 'r5',
          code: '105',
          stayStatus: 'reserved',
          started: true,
          ended: false,
        },
      ],
    });
    const rooms = await svc.rooms(HOTEL);
    expect(rooms.map((r) => r.state)).toEqual([
      'free',
      'inactive',
      'occupied',
      'overdue',
      'awaiting',
    ]);
    expect(rooms[2].current?.guestFullName).toBeNull();
    expect(rooms[2].current?.guestNickname).toBe(NICKNAME);
    expect(rooms[4].next?.bookingCode).toBe('7K4M2P');
    expect(JSON.stringify(rooms)).not.toContain(FULL_NAME);
    const call = query.mock.calls.find(([sql]) =>
      (sql as string).includes('FROM rooms r'),
    );
    expect(call?.[0]).toMatch(/WHERE r\.hotel_id = \$1/);
    expect((call as unknown[])[1]).toEqual([HOTEL]);
  });

  it('nut app Khach bat: an ho ten don direct tren so do, giu don kenh khac', async () => {
    const { svc } = service({
      privacy: { hotelAnonymous: false, guestAppAnonymous: true },
      bookings: [],
      stays: [],
      rooms: [
        {
          ...base,
          roomId: 'r1',
          code: '101',
          channelCode: 'direct',
          stayStatus: 'checked_in',
          started: true,
          ended: false,
        },
        {
          ...base,
          roomId: 'r2',
          code: '102',
          bookingId: B2,
          bookingRoomId: 's2',
          stayStatus: 'checked_in',
          started: true,
          ended: false,
        },
      ],
    });
    const [direct, walkIn] = await svc.rooms(HOTEL);
    expect(direct.current?.guestFullName).toBeNull();
    expect(direct.current?.guestNickname).toBe(NICKNAME);
    expect(JSON.stringify(direct)).not.toContain(FULL_NAME);
    expect(walkIn.current?.guestFullName).toBe(FULL_NAME);
  });

  it('khach cu con trong phong thi luot ke tiep khong doi trang thai', async () => {
    const { svc } = service({
      privacy: VISIBLE,
      bookings: [],
      stays: [],
      rooms: [
        {
          ...base,
          roomId: 'r1',
          code: '101',
          stayStatus: 'checked_in',
          started: true,
          ended: true,
        },
        {
          ...base,
          roomId: 'r1',
          code: '101',
          bookingRoomId: 's2',
          stayStatus: 'reserved',
          started: true,
          ended: false,
        },
      ],
    });
    const [room] = await svc.rooms(HOTEL);
    expect(room.state).toBe('overdue');
    expect(room.current?.bookingRoomId).toBe('s1');
    expect(room.next?.bookingRoomId).toBe('s2');
  });
});
