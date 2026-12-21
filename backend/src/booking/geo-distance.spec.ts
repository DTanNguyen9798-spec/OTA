import { describe, expect, it } from 'vitest';
import { distanceKm } from './geo-distance.js';

describe('distanceKm', () => {
  it('tính haversine và làm tròn 1 chữ số', () => {
    // Một độ kinh độ ở xích đạo ~ 111,19 km.
    expect(
      distanceKm({ lat: 0, lng: 0 }, { lat: 0, lng: 1 }),
    ).toBe(111.2);
    // Một độ vĩ độ ~ 111,19 km.
    expect(
      distanceKm({ lat: 10, lng: 106 }, { lat: 11, lng: 106 }),
    ).toBe(111.2);
  });

  it('cùng điểm là 0', () => {
    expect(
      distanceKm({ lat: 10.5, lng: 106.5 }, { lat: 10.5, lng: 106.5 }),
    ).toBe(0);
  });

  it('đối xứng hai chiều', () => {
    const a = { lat: 10.1, lng: 106.2 };
    const b = { lat: 10.3, lng: 106.9 };
    expect(distanceKm(a, b)).toBe(distanceKm(b, a));
  });

  it('thiếu toạ độ khu vực hoặc khách sạn thì null, không lỗi', () => {
    const p = { lat: 10, lng: 106 };
    expect(distanceKm({ lat: null, lng: null }, p)).toBeNull();
    expect(distanceKm(p, { lat: null, lng: null })).toBeNull();
    expect(distanceKm({ lat: 10, lng: null }, p)).toBeNull();
    expect(distanceKm(p, { lat: Number.NaN, lng: 106 })).toBeNull();
  });
});
