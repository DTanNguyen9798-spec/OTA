import {
  amendStaySchema,
  availabilityQuerySchema,
  bookingListSchema,
  checkInSchema,
  completeStaySchema,
  confirmSchema,
  extendSchema,
  guestNickname,
  holdSchema,
  inventoryQuerySchema,
  instant,
  notTooLong,
  walkInSchema,
} from './booking.schemas.js';

const UUID = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
const DAY_MS = 24 * 3_600_000;

describe('instant', () => {
  it('doi chuoi co mui gio thanh Date dung thoi diem', () => {
    const parsed = instant.parse('2026-12-15T14:00:00+07:00');
    expect(parsed).toBeInstanceOf(Date);
    expect(parsed.toISOString()).toBe('2026-12-15T07:00:00.000Z');
    expect(instant.parse('2026-12-15T07:00:00Z').toISOString()).toBe(
      '2026-12-15T07:00:00.000Z',
    );
  });

  it.each([
    '2026-12-15T14:00:00',
    '2026-12-15',
    '14:00',
    'not a date',
    '1734246000000',
  ])('tu choi %j vi thieu mui gio hoac sai dang', (input) => {
    const result = instant.safeParse(input);
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe(
      'Giờ phải có dạng ISO 8601 kèm múi giờ',
    );
  });
});

describe('availabilityQuerySchema', () => {
  it('nhan khoang dung 366 ngay', () => {
    const startsAt = '2026-01-01T00:00:00Z';
    const endsAt = new Date(Date.parse(startsAt) + 366 * DAY_MS).toISOString();
    expect(
      availabilityQuerySchema.safeParse({ startsAt, endsAt }).success,
    ).toBe(true);
  });

  it('tu choi khoang dai hon 366 ngay', () => {
    const startsAt = '2026-01-01T00:00:00Z';
    const endsAt = new Date(
      Date.parse(startsAt) + 366 * DAY_MS + 1,
    ).toISOString();
    const result = availabilityQuerySchema.safeParse({ startsAt, endsAt });
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe(
      'Khoảng thời gian quá dài, hãy kiểm tra lại ngày',
    );
  });

  it('sai dinh dang thi chi bao loi dinh dang, khong chay buoc kiem khoang', () => {
    const result = availabilityQuerySchema.safeParse({
      startsAt: 'x',
      endsAt: '2026-01-01T00:00:00Z',
    });
    expect(result.success).toBe(false);
    expect(result.error?.issues).toHaveLength(1);
    expect(result.error?.issues[0]?.path).toEqual(['startsAt']);
  });
});

describe('guestNickname', () => {
  it('cat khoang trang', () => {
    expect(guestNickname.parse('  Anh Ba  ')).toBe('Anh Ba');
  });

  it.each(['', '   ', 'a'.repeat(51), 'Anh\nBa', 'Anh\u0000Ba', 'Anh\tBa'])(
    'tu choi %j',
    (input) => {
      expect(guestNickname.safeParse(input).success).toBe(false);
    },
  );

  it('nhan chu co dau va emoji', () => {
    expect(guestNickname.parse('Chị Hằng 🌸')).toBe('Chị Hằng 🌸');
  });
});

describe('holdSchema', () => {
  const room = {
    roomTypeId: UUID,
    stayType: 'night',
    startsAt: '2026-12-15T14:00:00+07:00',
    endsAt: '2026-12-16T12:00:00+07:00',
  };

  it('nhan don hop le va chuan hoa du lieu', () => {
    const parsed = holdSchema.parse({
      channelCode: 'booking_com',
      rooms: [{ ...room, roomTypeId: UUID.toUpperCase() }],
    });
    expect(parsed.rooms[0]?.roomTypeId).toBe(UUID);
    expect(parsed.rooms[0]?.startsAt).toBeInstanceOf(Date);
    expect(parsed.guestNickname).toBeUndefined();
  });

  it('nhan xac nhan ky doi soat da qua, chi la boolean', () => {
    const body = { channelCode: 'g2j', rooms: [room] };
    expect(
      holdSchema.parse({ ...body, confirmEndedPeriod: true })
        .confirmEndedPeriod,
    ).toBe(true);
    expect(holdSchema.parse(body).confirmEndedPeriod).toBeUndefined();
    expect(
      holdSchema.safeParse({ ...body, confirmEndedPeriod: 'true' }).success,
    ).toBe(false);
  });

  it.each(['Booking', '1abc', 'agoda-x', 'a'.repeat(33), ''])(
    'tu choi ma kenh %j',
    (channelCode) => {
      expect(holdSchema.safeParse({ channelCode, rooms: [room] }).success).toBe(
        false,
      );
    },
  );

  it('so phong phai tu 1 den 20', () => {
    const ok = (n: number) =>
      holdSchema.safeParse({
        channelCode: 'direct',
        rooms: Array.from({ length: n }, () => room),
      }).success;
    expect(ok(0)).toBe(false);
    expect(ok(1)).toBe(true);
    expect(ok(20)).toBe(true);
    expect(ok(21)).toBe(false);
  });

  it('kiem do dai khoang o tung phong', () => {
    const result = holdSchema.safeParse({
      channelCode: 'direct',
      rooms: [room, { ...room, endsAt: '2028-01-01T00:00:00Z' }],
    });
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.path).toEqual(['rooms', 1]);
  });

  it('tu choi loai luu tru la va truong thua trong phong', () => {
    expect(
      holdSchema.safeParse({
        channelCode: 'direct',
        rooms: [{ ...room, stayType: 'week' }],
      }).success,
    ).toBe(false);
    expect(
      holdSchema.safeParse({
        channelCode: 'direct',
        rooms: [{ ...room, price: 1 }],
      }).success,
    ).toBe(false);
  });
});

describe('confirmSchema', () => {
  it('nhan request khong co body', () => {
    expect(confirmSchema.parse(undefined)).toEqual({});
  });

  it('viet hoa va cat ma don cua kenh', () => {
    expect(confirmSchema.parse({ externalCode: ' ab12/x#3 ' })).toEqual({
      externalCode: 'AB12/X#3',
    });
  });

  it.each(['', '-AB', 'AB 12', 'MÃ1', 'A'.repeat(65)])(
    'tu choi ma %j',
    (externalCode) => {
      expect(confirmSchema.safeParse({ externalCode }).success).toBe(false);
    },
  );
});

describe('checkInSchema', () => {
  it('nhan body rong va roomId tuy chon', () => {
    expect(checkInSchema.parse(undefined)).toEqual({});
    expect(checkInSchema.parse({ roomId: UUID.toUpperCase() })).toEqual({
      roomId: UUID,
    });
  });
});

describe('extendSchema va walkInSchema', () => {
  it('extend bat buoc endsAt co mui gio', () => {
    expect(extendSchema.safeParse({}).success).toBe(false);
    expect(
      extendSchema.safeParse({ endsAt: '2026-12-16T12:00:00' }).success,
    ).toBe(false);
  });

  it('walk-in nhan biet danh tuy chon va tu choi truong thua', () => {
    const base = {
      roomId: UUID,
      stayType: 'hour',
      endsAt: '2026-12-15T16:00:00+07:00',
    };
    expect(walkInSchema.safeParse(base).success).toBe(true);
    expect(
      walkInSchema.safeParse({ ...base, guestNickname: 'Anh Ba' }).success,
    ).toBe(true);
    expect(
      walkInSchema.safeParse({ ...base, startsAt: base.endsAt }).success,
    ).toBe(false);
  });
});

describe('bookingListSchema', () => {
  const from = '2026-12-01T00:00:00+07:00';
  const to = '2026-12-31T00:00:00+07:00';

  it('ap mac dinh va doi co boolean tu query string', () => {
    expect(bookingListSchema.parse({ from, to })).toEqual({
      from: new Date(from),
      to: new Date(to),
      unsettled: false,
      awaitingAck: false,
      limit: 50,
    });
    const parsed = bookingListSchema.parse({
      unsettled: 'true',
      limit: '20',
      after: UUID.toUpperCase(),
    });
    expect(parsed).toMatchObject({ unsettled: true, limit: 20, after: UUID });
  });

  it('cho phep bo from/to khi loc awaitingAck', () => {
    expect(bookingListSchema.safeParse({ awaitingAck: 'true' }).success).toBe(
      true,
    );
  });

  it.each([
    [{}, 'Cần from và to, hoặc unsettled=true, hoặc awaitingAck=true'],
    [{ from }, 'from và to phải đi cùng nhau'],
    [{ to, unsettled: 'true' }, 'from và to phải đi cùng nhau'],
    [{ from: to, to: from }, 'to phải sau from'],
    [{ from, to: from }, 'to phải sau from'],
    [
      { from, to: '2028-01-01T00:00:00Z' },
      'Khoảng thời gian quá dài, hãy kiểm tra lại ngày',
    ],
  ])('tu choi %j', (input, message) => {
    const result = bookingListSchema.safeParse(input);
    expect(result.success).toBe(false);
    expect(result.error?.issues.map((i) => i.message)).toEqual([message]);
  });

  it.each([
    { unsettled: 'yes' },
    { unsettled: true },
    { status: 'checked_in', from, to },
    { limit: '0', from, to },
    { limit: '201', from, to },
    { guestNickname: 'Ba', from, to },
  ])('tu choi tham so sai %j', (input) => {
    expect(bookingListSchema.safeParse(input).success).toBe(false);
  });
});

describe('completeStaySchema', () => {
  it('bắt buộc phòng và lý do có chữ, cắt khoảng trắng', () => {
    expect(completeStaySchema.safeParse({ reason: 'x' }).success).toBe(false);
    expect(completeStaySchema.safeParse({ roomId: UUID }).success).toBe(false);
    expect(
      completeStaySchema.safeParse({ roomId: UUID, reason: '   ' }).success,
    ).toBe(false);
    expect(
      completeStaySchema.safeParse({ roomId: 'abc', reason: 'x' }).success,
    ).toBe(false);
    expect(
      completeStaySchema.safeParse({ roomId: UUID, reason: 'a\nb' }).success,
    ).toBe(false);
    expect(
      completeStaySchema.safeParse({ roomId: UUID, reason: 'x'.repeat(501) })
        .success,
    ).toBe(false);
    expect(
      completeStaySchema.parse({ roomId: UUID, reason: '  Quen nhan phong ' }),
    ).toEqual({ roomId: UUID, reason: 'Quen nhan phong' });
  });

  it('không nhận giờ vào/ra từ app: giờ lấy theo đơn', () => {
    for (const extra of [
      { startsAt: '2026-12-16T10:00:00+07:00' },
      { endsAt: '2026-12-16T12:00:00+07:00' },
      { status: 'checked_out' },
    ]) {
      expect(
        completeStaySchema.safeParse({ roomId: UUID, reason: 'x', ...extra })
          .success,
      ).toBe(false);
    }
    expect(
      completeStaySchema.parse({
        roomId: UUID,
        reason: 'x',
        confirmEndedPeriod: true,
      }).confirmEndedPeriod,
    ).toBe(true);
  });
});

describe('amendStaySchema', () => {
  const at = (hour: number) =>
    `2026-12-16T${String(hour).padStart(2, '0')}:00:00+07:00`;

  it('bắt buộc lý do có chữ, cắt khoảng trắng', () => {
    expect(amendStaySchema.safeParse({ endsAt: at(14) }).success).toBe(false);
    expect(
      amendStaySchema.safeParse({ reason: '   ', endsAt: at(14) }).success,
    ).toBe(false);
    expect(
      amendStaySchema.safeParse({ reason: 'a\u0000b', endsAt: at(14) }).success,
    ).toBe(false);
    expect(
      amendStaySchema.safeParse({ reason: 'x'.repeat(501), endsAt: at(14) })
        .success,
    ).toBe(false);
    const parsed = amendStaySchema.parse({
      reason: '  Sai gio ',
      endsAt: at(14),
    });
    expect(parsed.reason).toBe('Sai gio');
    expect(parsed.endsAt).toEqual(new Date(at(14)));
    expect(parsed.startsAt).toBeUndefined();
  });

  it('phải có ít nhất một giờ, kèm múi giờ', () => {
    expect(amendStaySchema.safeParse({ reason: 'x' }).success).toBe(false);
    expect(
      amendStaySchema.safeParse({
        reason: 'x',
        startsAt: '2026-12-16T12:00:00',
      }).success,
    ).toBe(false);
    expect(
      amendStaySchema.safeParse({ reason: 'x', startsAt: at(12) }).success,
    ).toBe(true);
  });

  it('giờ ra phải sau giờ vào, không quá dài', () => {
    expect(
      amendStaySchema.safeParse({
        reason: 'x',
        startsAt: at(14),
        endsAt: at(12),
      }).success,
    ).toBe(false);
    expect(
      amendStaySchema.safeParse({
        reason: 'x',
        startsAt: at(12),
        endsAt: new Date(Date.parse(at(12)) + 367 * DAY_MS).toISOString(),
      }).success,
    ).toBe(false);
  });

  it('chỉ một giờ thì schema không biết độ dài, để service kiểm sau khi ghép', () => {
    const far = new Date(Date.parse(at(12)) + 367 * DAY_MS).toISOString();
    expect(
      amendStaySchema.safeParse({ reason: 'x', endsAt: far }).success,
    ).toBe(true);
    const startsAt = new Date(at(12));
    expect(
      notTooLong({
        startsAt,
        endsAt: new Date(startsAt.getTime() + 366 * DAY_MS),
      }),
    ).toBe(true);
    expect(
      notTooLong({
        startsAt,
        endsAt: new Date(startsAt.getTime() + 366 * DAY_MS + 1),
      }),
    ).toBe(false);
  });

  it('không nhận phòng, tiền hay trạng thái', () => {
    for (const extra of [
      { roomId: UUID },
      { priceVnd: 100000 },
      { status: 'checked_in' },
    ]) {
      expect(
        amendStaySchema.safeParse({ reason: 'x', endsAt: at(14), ...extra })
          .success,
      ).toBe(false);
    }
  });
});

describe('inventoryQuerySchema', () => {
  it('nhận khoảng tối đa 7 ngày', () => {
    const r = inventoryQuerySchema.safeParse({
      startsAt: '2026-12-28T00:00:00+07:00',
      endsAt: '2027-01-04T00:00:00+07:00',
    });
    expect(r.success).toBe(true);
  });
  it('chặn khoảng quá 7 ngày', () => {
    const r = inventoryQuerySchema.safeParse({
      startsAt: '2026-12-01T00:00:00+07:00',
      endsAt: '2026-12-20T00:00:00+07:00',
    });
    expect(r.success).toBe(false);
  });
  it('chặn giờ không có múi giờ', () => {
    const r = inventoryQuerySchema.safeParse({
      startsAt: '2026-12-28T00:00:00',
      endsAt: '2026-12-29T00:00:00+07:00',
    });
    expect(r.success).toBe(false);
  });
});
