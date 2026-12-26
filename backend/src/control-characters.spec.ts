import { createAlertContactSchema } from './alert/alert-contact.schemas.js';
import { createAreaSchema } from './area/area.schemas.js';
import { guestNickname } from './booking/booking.schemas.js';
import { createRoomTypeSchema } from './hotel/room-setup.js';
import { approvePaymentsSchema } from './payment/payment-review.js';
import { lockPeriodSchema } from './settlement/settlement-lock.js';
import { displayNameSchema } from './staff/staff.schemas.js';

// PostgreSQL không lưu được ký tự NUL, và `jsonb` (nhật ký) không nhận nửa ký tự emoji:
// không chặn ở cửa thì máy chủ trả 500 thay vì 400.
describe('ký tự điều khiển trong chữ gửi lên', () => {
  const review = (note: string) =>
    approvePaymentsSchema.safeParse({
      requestId: '3f2504e0-4f89-41d3-9a0c-0305e82c3302',
      items: [
        {
          paymentId: '3f2504e0-4f89-41d3-9a0c-0305e82c3301',
          receivedVnd: 100_000,
          outcome: 'matched',
          note,
        },
      ],
    }).success;
  const checks: [string, (text: string) => boolean][] = [
    ['tên khu vực', (name) => createAreaSchema.safeParse({ name }).success],
    ['tên nhân viên', (name) => displayNameSchema.safeParse(name).success],
    [
      'nhãn số nhận tin',
      (label) =>
        createAlertContactSchema.safeParse({ label, phone: '0901234567' })
          .success,
    ],
    ['biệt danh', (name) => guestNickname.safeParse(name).success],
    [
      'tên hạng phòng',
      (name) => createRoomTypeSchema.safeParse({ code: 'T1', name }).success,
    ],
    [
      'mã kênh khi khoá kỳ',
      (channelCode) =>
        lockPeriodSchema.safeParse({ channelCode, from: '2026-12-01' }).success,
    ],
    ['ghi chú duyệt tiền', review],
  ];

  it.each(checks)(
    '%s: chữ và emoji được, NUL và nửa emoji bị từ chối',
    (_, accepts) => {
      expect(accepts('Quầy một')).toBe(true);
      expect(accepts('Quầy 👨‍👩‍👧')).toBe(true);
      expect(accepts('Quầy\u0000một')).toBe(false);
      expect(accepts('Quầy\ud83d')).toBe(false);
      expect(accepts('Quầy\udc68một')).toBe(false);
    },
  );

  it('ghi chú duyệt tiền xuống dòng được', () => {
    expect(review('Dòng một\nDòng hai')).toBe(true);
  });
});
