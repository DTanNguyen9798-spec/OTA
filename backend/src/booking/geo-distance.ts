const EARTH_RADIUS_KM = 6371;

export interface GeoPoint {
  lat: number | null;
  lng: number | null;
}

const rad = (deg: number): number => (deg * Math.PI) / 180;

/**
 * Khoảng cách đường chim bay (haversine) từ tâm khu vực tới khách sạn, làm tròn 1 chữ số
 * thập phân. Chỉ dùng toạ độ khu vực và khách sạn, không có vị trí khách. Thiếu toạ độ
 * (hoặc toạ độ không hợp lệ) thì trả null.
 */
export function distanceKm(center: GeoPoint, hotel: GeoPoint): number | null {
  const { lat: lat1, lng: lng1 } = center;
  const { lat: lat2, lng: lng2 } = hotel;
  if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) return null;
  if (![lat1, lng1, lat2, lng2].every(Number.isFinite)) return null;
  const dLat = rad(lat2 - lat1);
  const dLng = rad(lng2 - lng1);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(dLng / 2) ** 2;
  const km = 2 * EARTH_RADIUS_KM * Math.asin(Math.min(1, Math.sqrt(h)));
  return Math.round(km * 10) / 10;
}
