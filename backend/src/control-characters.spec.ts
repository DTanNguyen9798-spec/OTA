import { createAlertContactSchema } from './alert/alert-contact.schemas.js';
import { createAreaSchema } from './area/area.schemas.js';
import { approvePaymentsSchema } from './payment/payment-review.js';
import { lockPeriodSchema } from './settlement/settlement-lock.js';
import { displayNameSchema } from './staff/staff.schemas.js';

// PostgreSQL không lưu được ký tự NUL: không chặn ở cửa thì máy chủ trả 500 thay vì 400.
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
    [
      'mã kênh khi khoá kỳ',
      (channelCode) =>
        lockPeriodSchema.safeParse({ channelCode, from: '2026-12-01' }).success,
    ],
    ['ghi chú duyệt tiền', review],
  ];

  it.each(checks)('%s: chữ thường được, NUL bị từ chối', (_, accepts) => {
    expect(accepts('Quầy một')).toBe(true);
    expect(accepts('Quầy\u0000một')).toBe(false);
  });

  it('ghi chú duyệt tiền xuống dòng được', () => {
    expect(review('Dòng một\nDòng hai')).toBe(true);
  });
});
