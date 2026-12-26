import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { readableEmail } from '../readable-email.js';
import { parseEzcloudEmail } from './ezcloud.js';
import { parseG2jEmail } from './g2j.js';

// Thư thật có phần chữ thuần và `readableEmail` ưu tiên phần này: bố cục khác bản HTML.
const text = (name: string) =>
  readableEmail(
    readFileSync(
      new URL(`../../../test/fixtures/email/${name}.eml`, import.meta.url),
    ),
  );

describe('phần chữ thuần của thư thật', () => {
  it('G2J: có dòng gạch ngang, tên khách in đậm bằng dấu sao', () => {
    const result = parseG2jEmail(text('g2j-moi-theo-gio-chu-thuan'));
    expect(result).toMatchObject({
      ok: true,
      booking: {
        externalCode: '5000001',
        guestName: 'Khách Mẫu',
        roomTypeName: 'FS Theo giờ - DELUXE HOTEL',
        startsAt: new Date('2026-12-14T16:30:00+07:00'),
        amounts: { discountVnd: 222000, paidVnd: 221000 },
      },
    });
  });

  it.each([
    ['ezcloud-moi-agoda-chu-thuan', 1, 700000],
    ['ezcloud-moi-ctrip-2-phong-chu-thuan', 2, 2783896],
  ])('%s: ngày và gói giá cách nhau bằng dấu cách', (name, rooms, total) => {
    const result = parseEzcloudEmail(text(name));
    expect(result).toMatchObject({
      ok: true,
      booking: { amounts: { totalVnd: total } },
    });
    expect(result.ok && result.booking.rooms).toHaveLength(rooms);
  });
});
