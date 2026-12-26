import { z } from 'zod';

/**
 * Hồ sơ khai lưu trú của MỘT người (docs/nghiep-vu-khach-san.md mục 5). Chỉ các trường tài
 * liệu nêu; phòng và giờ vào/ra lấy từ lượt ở. Trường nào cũng được bỏ trống: lễ tân nhập
 * dần, API trả danh sách trường còn thiếu.
 *
 * Chỗ tài liệu chưa rõ, chọn phương án thu ít nhất (chưa hỏi chủ dự án):
 * - Giới tính: chỉ `male`/`female` như trên giấy tờ.
 * - Loại giấy tờ: `cccd` (căn cước), `passport` (hộ chiếu), `other`. Không thu ảnh giấy tờ.
 * - Quốc tịch: mã 2 chữ cái (ISO 3166-1, vd `VN`).
 * - Địa chỉ: một dòng chữ, không tách tỉnh/huyện/xã.
 *
 * Thông báo lỗi không nhắc lại giá trị đã gửi.
 */
export const STAY_GUEST_FIELDS = [
  'fullName',
  'birthDate',
  'gender',
  'documentType',
  'documentNumber',
  'nationality',
  'address',
  'phone',
] as const;
export type StayGuestField = (typeof STAY_GUEST_FIELDS)[number];

/** Chuỗi rỗng hay chỉ có khoảng trắng coi như bỏ trống. */
const blankable = <T extends z.ZodType>(schema: T) =>
  z
    .preprocess(
      (value) =>
        typeof value === 'string' && value.trim() === '' ? null : value,
      schema.nullable(),
    )
    .optional();

/**
 * Ký tự điều khiển (vd NUL) bị PostgreSQL từ chối: báo 400 thay vì lỗi
 * máy chủ. Tab, xuống dòng (dán từ Excel) thì đổi thành dấu cách.
 */
const text = (max: number) =>
  blankable(
    z
      .string()
      .overwrite((value) => value.replace(/[\t\r\n]+/g, ' '))
      .trim()
      .normalize('NFC')
      .max(max, `Tối đa ${max} ký tự`)
      .regex(/^[^\p{Cc}\p{Cs}]*$/u, 'Có ký tự không hợp lệ'),
  );

const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

// Người ở khách sạn Việt Nam (UTC+7): từ 0:00 đến 7:00 giờ VN, ngày UTC còn là hôm qua.
const todayInVietnam = () =>
  new Date(Date.now() + 7 * 3_600_000).toISOString().slice(0, 10);

const birthDate = z.string().refine((value) => {
  const match = DATE.exec(value);
  if (!match) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return (
    !Number.isNaN(date.getTime()) &&
    date.toISOString().startsWith(value) &&
    Number(match[1]) >= 1900 &&
    value <= todayInVietnam()
  );
}, 'Ngày sinh phải dạng YYYY-MM-DD, không ở tương lai');

const profileShape = {
  fullName: text(100),
  birthDate: blankable(birthDate),
  gender: blankable(z.enum(['male', 'female'])),
  documentType: blankable(z.enum(['cccd', 'passport', 'other'])),
  documentNumber: blankable(
    z
      .string()
      .trim()
      .toUpperCase()
      .regex(
        /^[A-Z0-9]{1,20}$/,
        'Số giấy tờ chỉ gồm chữ và số, tối đa 20 ký tự',
      ),
  ),
  nationality: blankable(
    z
      .string()
      .trim()
      .toUpperCase()
      .regex(/^[A-Z]{2}$/, 'Quốc tịch là mã 2 chữ cái, vd VN'),
  ),
  address: text(255),
  phone: blankable(
    z
      .string()
      .trim()
      .regex(/^\+?[0-9 .-]{6,20}$/, 'Số điện thoại không hợp lệ'),
  ),
};

export const stayGuestProfileSchema = z.strictObject(profileShape);
export type StayGuestInput = z.infer<typeof stayGuestProfileSchema>;

/**
 * `updatedAt` của bản hồ sơ người bấm đang thấy. Hồ sơ đã đổi từ lúc đó thì 409
 * `stay_guest_changed`. Bỏ trống: app bản cũ, không kiểm.
 */
const expectedUpdatedAt = z.iso.datetime({ offset: true }).optional();

export const stayGuestUpdateSchema = z.strictObject({
  ...profileShape,
  expectedUpdatedAt,
});
export type StayGuestUpdate = z.infer<typeof stayGuestUpdateSchema>;

/** App bản cũ bấm "Đã khai" không gửi body. */
export const stayGuestDeclareSchema = z.preprocess(
  (value) => value ?? {},
  z.strictObject({ expectedUpdatedAt }),
);
export type StayGuestDeclare = z.infer<typeof stayGuestDeclareSchema>;

/** Hồ sơ đã chuẩn hoá: đủ mọi trường, chuỗi rỗng thành null. */
export type StayGuestProfile = Record<StayGuestField, string | null>;

export function normalizeProfile(input: StayGuestInput): StayGuestProfile {
  const profile = {} as StayGuestProfile;
  for (const field of STAY_GUEST_FIELDS) {
    const value = input[field];
    profile[field] = value ? value : null;
  }
  return profile;
}

export function missingFields(profile: StayGuestProfile): StayGuestField[] {
  return STAY_GUEST_FIELDS.filter((field) => profile[field] === null);
}
