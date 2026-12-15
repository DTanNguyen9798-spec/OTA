import { guestFields } from '../booking/booking-list.service.js';
import {
  GUEST_APP_CHANNEL,
  guestDetailsVisible,
  updateGuestPrivacySchema,
} from './guest-privacy.js';

// Bốn tổ hợp hai nút (phương án A, chốt 15/12/2026): đơn từ app Khách chỉ hiện đầy đủ khi
// CẢ HAI nút đều tắt; đơn kênh khác chỉ theo nút của khách sạn.
const COMBOS = [
  // hotelAnonymous, guestAppAnonymous, đơn app Khách, đơn kênh khác
  [true, true, false, false],
  [true, false, false, false],
  [false, true, false, true],
  [false, false, true, true],
] as const;

describe('guestDetailsVisible', () => {
  it.each(COMBOS)(
    'khách sạn ẩn=%s, app Khách ẩn=%s: đơn app %s, đơn khác %s',
    (hotelAnonymous, guestAppAnonymous, app, other) => {
      const flags = { hotelAnonymous, guestAppAnonymous };
      expect(guestDetailsVisible(flags, GUEST_APP_CHANNEL)).toBe(app);
      expect(guestDetailsVisible(flags, 'zalo')).toBe(other);
      expect(guestDetailsVisible(flags, 'walk_in')).toBe(other);
    },
  );

  it('đơn app Khách là kênh direct', () => {
    expect(GUEST_APP_CHANNEL).toBe('direct');
  });
});

describe('guestFields', () => {
  const guest = { guestNickname: 'Bin', guestFullName: 'nguyen van a' };

  it.each(COMBOS)(
    'khách sạn ẩn=%s, app Khách ẩn=%s',
    (hotelAnonymous, guestAppAnonymous, app, other) => {
      const flags = { hotelAnonymous, guestAppAnonymous };
      for (const [channel, visible] of [
        [GUEST_APP_CHANNEL, app],
        ['zalo', other],
      ] as const) {
        expect(guestFields(flags, channel, guest)).toEqual({
          guestNickname: 'Bin',
          guestFullName: visible ? 'nguyen van a' : null,
          guestAnonymous: !visible,
        });
      }
    },
  );
});

describe('updateGuestPrivacySchema', () => {
  it.each([true, false])('nhận %s', (anonymous) => {
    expect(updateGuestPrivacySchema.parse({ anonymous })).toEqual({
      anonymous,
    });
  });

  it.each([
    ['chuỗi', { anonymous: 'true' }],
    ['số', { anonymous: 1 }],
    ['null', { anonymous: null }],
    ['rỗng', {}],
    ['thừa trường', { anonymous: true, hotelId: 'x' }],
  ])('từ chối %s', (_, body) => {
    expect(updateGuestPrivacySchema.safeParse(body).success).toBe(false);
  });
});
