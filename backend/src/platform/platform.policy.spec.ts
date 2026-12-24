import { StaffPolicy } from '../staff/staff.policy.js';
import { STAFF_ROLES, type StaffUser } from '../staff/staff.types.js';
import { PlatformPolicy } from './platform.policy.js';
import type { PlatformAdmin } from './platform.types.js';

const admin: PlatformAdmin = {
  kind: 'platform_admin',
  id: 'a',
  code: 'QTHT',
  displayName: 'Quản trị',
  sessionId: 's',
};
const staff = (role: StaffUser['role']) =>
  ({ id: 's', hotelId: 'h', code: 'CHU', role }) as StaffUser;

describe('PlatformPolicy', () => {
  const policy = new PlatformPolicy();

  it('chỉ quản trị hệ thống được sửa khu vực', () => {
    expect(policy.manageAreas(admin)).toBe(true);
    expect(policy.manageAreas(null)).toBe(false);
  });

  it('mọi vai trò khách sạn, kể cả chủ, bị từ chối', () => {
    for (const role of STAFF_ROLES) {
      expect(policy.manageAreas(staff(role) as unknown as PlatformAdmin)).toBe(
        false,
      );
    }
  });

  it('chỉ quản trị hệ thống được đổi nút ẩn danh của app Khách', () => {
    expect(policy.manageGuestAppPrivacy(admin)).toBe(true);
    expect(policy.manageGuestAppPrivacy(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageGuestAppPrivacy(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được đặt toạ độ khách sạn', () => {
    expect(policy.manageHotelLocations(admin)).toBe(true);
    expect(policy.manageHotelLocations(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageHotelLocations(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được thêm, sửa, bật/tắt kênh', () => {
    expect(policy.manageChannels(admin)).toBe(true);
    expect(policy.manageChannels(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageChannels(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được thêm điều khoản kênh, chủ khách sạn cũng không', () => {
    expect(policy.manageChannelTerms(admin)).toBe(true);
    expect(policy.manageChannelTerms(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageChannelTerms(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được map hạng phòng theo kênh', () => {
    expect(policy.manageChannelRoomMap(admin)).toBe(true);
    expect(policy.manageChannelRoomMap(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageChannelRoomMap(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được xử lý thư không nhận ra khách sạn', () => {
    expect(policy.manageUnmatchedEmails(admin)).toBe(true);
    expect(policy.manageUnmatchedEmails(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.manageUnmatchedEmails(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống được mở tay máy khách bị chặn vì không đến', () => {
    expect(policy.resetGuestNoShows(admin)).toBe(true);
    expect(policy.resetGuestNoShows(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.resetGuestNoShows(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống xem được nhật ký hệ thống, chủ khách sạn cũng không', () => {
    expect(policy.viewPlatformAuditLog(admin)).toBe(true);
    expect(policy.viewPlatformAuditLog(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.viewPlatformAuditLog(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('chỉ quản trị hệ thống dùng được phiên quản trị (xem mình, đăng xuất)', () => {
    expect(policy.useOwnSession(admin)).toBe(true);
    expect(policy.useOwnSession(null)).toBe(false);
    for (const role of STAFF_ROLES) {
      expect(
        policy.useOwnSession(staff(role) as unknown as PlatformAdmin),
      ).toBe(false);
    }
  });

  it('đối tượng giả mạo thiếu kind đúng bị từ chối', () => {
    for (const fake of [
      { ...admin, kind: 'staff' },
      { id: 'a', code: 'QTHT' },
      { kind: 'PLATFORM_ADMIN' },
    ]) {
      expect(policy.manageAreas(fake as unknown as PlatformAdmin)).toBe(false);
    }
  });
});

describe('StaffPolicy với quản trị hệ thống', () => {
  it('quản trị hệ thống không có quyền nào của khách sạn', () => {
    const policy = new StaffPolicy();
    const asStaff = admin as unknown as StaffUser;
    for (const ability of [
      'operateBookings',
      'approvePayments',
      'approveChannelBookings',
      'viewRawEmails',
      'grantApprovals',
      'viewAuditLog',
      'manageStaff',
      'manageBookingRules',
      'assignHotelArea',
    ] as const) {
      expect(policy[ability](asStaff)).toBe(false);
    }
  });
});
