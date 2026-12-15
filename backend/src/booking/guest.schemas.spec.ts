import {
  guestConfirmSchema,
  guestHoldSchema,
  hotelSearchSchema,
  offersQuerySchema,
} from './guest.schemas.js';

const HOTEL = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
const ROOM_TYPE = '9b2e1c4a-7d3f-4e8a-b1c2-0a1b2c3d4e5f';
const window = {
  stayType: 'night',
  startsAt: '2026-12-15T14:00:00+07:00',
  endsAt: '2026-12-16T12:00:00+07:00',
};

describe('guestHoldSchema', () => {
  it('nhan giu cho mot phong va chuan hoa id, gio', () => {
    const parsed = guestHoldSchema.parse({
      hotelId: HOTEL.toUpperCase(),
      roomTypeId: ROOM_TYPE,
      ...window,
    });
    expect(parsed.hotelId).toBe(HOTEL);
    expect(parsed.startsAt.toISOString()).toBe('2026-12-15T07:00:00.000Z');
  });

  // App khach khong duoc tu chon kenh, gia hay so luong phong.
  it.each([
    { channelCode: 'booking_com' },
    { price: 0 },
    { rooms: [] },
    { guestNickname: 'Ba' },
  ])('tu choi truong khong duoc phep %j', (extra) => {
    expect(
      guestHoldSchema.safeParse({
        hotelId: HOTEL,
        roomTypeId: ROOM_TYPE,
        ...window,
        ...extra,
      }).success,
    ).toBe(false);
  });

  it('tu choi gio khong co mui gio va id sai', () => {
    expect(
      guestHoldSchema.safeParse({
        hotelId: HOTEL,
        roomTypeId: ROOM_TYPE,
        ...window,
        startsAt: '2026-12-15T14:00:00',
      }).success,
    ).toBe(false);
    expect(
      guestHoldSchema.safeParse({
        hotelId: 'ks01',
        roomTypeId: ROOM_TYPE,
        ...window,
      }).success,
    ).toBe(false);
  });
});

describe('guestConfirmSchema', () => {
  it('bat buoc biet danh va dung chung luat biet danh', () => {
    expect(guestConfirmSchema.parse({ nickname: '  Chi Lan ' })).toEqual({
      nickname: 'Chi Lan',
    });
    expect(guestConfirmSchema.safeParse({}).success).toBe(false);
    expect(guestConfirmSchema.safeParse({ nickname: 'a\nb' }).success).toBe(
      false,
    );
  });
});

describe('offersQuerySchema va hotelSearchSchema', () => {
  it('offers chi nhan khung gio', () => {
    expect(offersQuerySchema.safeParse(window).success).toBe(true);
    expect(
      offersQuerySchema.safeParse({ ...window, hotelId: HOTEL }).success,
    ).toBe(false);
    expect(
      offersQuerySchema.safeParse({ ...window, stayType: 'week' }).success,
    ).toBe(false);
  });

  it('tim khach san bat buoc areaId hop le', () => {
    expect(hotelSearchSchema.safeParse(window).success).toBe(false);
    expect(
      hotelSearchSchema.parse({ areaId: HOTEL.toUpperCase(), ...window })
        .areaId,
    ).toBe(HOTEL);
  });
});
