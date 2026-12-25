import { StaffPolicy } from './staff.policy.js';
import {
  STAFF_PERMISSIONS,
  STAFF_ROLES,
  StaffPermission,
  StaffRole,
  StaffUser,
} from './staff.types.js';

const policy = new StaffPolicy();
const as = (role: StaffRole, permissions: StaffPermission[] = []) =>
  ({ role, permissions }) as StaffUser;

// Bảng chủ dự án đã chốt (docs/nghiep-vu-khach-san.md, mục 11).
const TABLE = {
  operateBookings: ['owner', 'manager', 'receptionist'],
  editClosedBookings: ['owner', 'manager', 'receptionist'],
  // "Khách đã ở xong" cho lượt quên nhận phòng: Chủ, Quản lý (chủ dự án chốt câu 98: A).
  completeMissedStays: ['owner', 'manager'],
  // "Đã dọn xong" (câu 101: A): như nhận, trả phòng (tự chọn).
  markRoomsCleaned: ['owner', 'manager', 'receptionist'],
  // Khoá phòng và số phòng mở bán: chủ dự án chốt, kế toán không.
  manageRoomSales: ['owner', 'manager', 'receptionist'],
  // Chốt 15/12/2026: chỉ Chủ duyệt (mục 11, câu 10), trừ khi Chủ cấp riêng (test dưới).
  approvePayments: ['owner'],
  approveChannelBookings: ['owner'],
  // Thư gốc của kênh: chỉ Chủ, không cấp riêng được (thiết kế nhận đơn email, mục 4).
  viewRawEmails: ['owner'],
  grantApprovals: ['owner'],
  viewCurrentGuestDocuments: ['owner', 'manager', 'receptionist'],
  viewPastGuestDocuments: ['owner', 'manager'],
  // Không có trong bảng chốt: theo giấy tờ khách đang ở (chặt nhất, chưa hỏi).
  declareStayGuests: ['owner', 'manager', 'receptionist'],
  // Tra khách cũ dùng giấy tờ khách cũ: theo quyền trên (chặt nhất, chưa hỏi).
  lookupPastGuests: ['owner', 'manager'],
  viewAuditLog: ['owner'],
  // Xoá hồ sơ lưu trú nhập nhầm: chỉ Chủ (chủ dự án TL "A", mục 39 hàng chờ).
  deleteStayGuests: ['owner'],
  manageStaff: ['owner', 'manager'],
  // Q5 chưa chốt, đang theo đề xuất trong docs/thiet-ke-nhan-don.md.
  manageAlertContacts: ['owner', 'manager'],
  // Không có trong bảng chốt: ai nhận đơn cũng xem (để quầy biết hết hạn mức), sửa theo số nhận tin.
  viewAlertSettings: ['owner', 'manager', 'receptionist'],
  manageAlertSettings: ['owner', 'manager'],
  // Không có trong tài liệu: tự chọn chủ, quản lý (số đo nhận đơn, mục 6 thiết kế nhận đơn).
  viewAckStats: ['owner', 'manager'],
  // Không có trong bảng chốt: tự chọn khi làm quy tắc nhận khách (mục 1).
  viewBookingRules: ['owner', 'manager', 'receptionist', 'accountant'],
  manageBookingRules: ['owner', 'manager'],
  // Không có trong bảng chốt: theo mẫu quy tắc nhận khách (phút dọn phòng, mục 8).
  viewCleaning: ['owner', 'manager', 'receptionist', 'accountant'],
  manageCleaning: ['owner', 'manager'],
  // Không có trong bảng chốt: thêm hạng phòng, phòng theo mẫu bảng giá.
  manageRooms: ['owner', 'manager'],
  // Bảng giá theo hạng phòng: ai cũng xem để báo giá; sửa theo mẫu quy tắc nhận khách.
  viewRoomRates: ['owner', 'manager', 'receptionist', 'accountant'],
  manageRoomRates: ['owner', 'manager'],
  // Gán, gỡ khu vực cho khách sạn mình (phương án B, chốt 15/12/2026).
  assignHotelArea: ['owner'],
  // Nút ẩn danh của khách sạn (chốt 15/12/2026), theo mẫu quy tắc nhận khách.
  viewGuestPrivacy: ['owner', 'manager', 'receptionist', 'accountant'],
  manageGuestPrivacy: ['owner', 'manager'],
  // Kết ca (câu 102: A): người ghi tiền tại quầy kết ca; Chủ, Quản lý xem lại phiếu.
  closeCashShifts: ['owner', 'manager', 'receptionist'],
  viewCashShifts: ['owner', 'manager'],
  // Không có trong bảng chốt: ghi thu theo quyền vận hành booking, Kế toán chỉ xem.
  recordPayments: ['owner', 'manager', 'receptionist'],
  viewPayments: ['owner', 'manager', 'receptionist', 'accountant'],
  // Giá của booking đã huỷ hoặc đã có khoản thu (review PR #108).
  editLockedPrice: ['owner', 'manager'],
  // Đơn không hoàn tiền và kênh được áp dụng (chủ dự án chốt, câu 52).
  markNonRefundable: ['owner', 'manager', 'receptionist'],
  manageNonRefundableChannels: ['owner'],
  // Ngưỡng đóng kênh (chốt 24/12/2026).
  viewChannelThresholds: ['owner', 'manager', 'receptionist', 'accountant'],
  manageChannelThresholds: ['owner', 'manager'],
  // Câu 68: Chủ, Kế toán khoá kỳ; chỉ Chủ mở khoá.
  lockSettlements: ['owner', 'accountant'],
  unlockSettlements: ['owner'],
  // Không có trong bảng chốt: báo cáo đối soát kênh cho Chủ, Quản lý, Kế toán.
  viewSettlements: ['owner', 'manager', 'accountant'],
} as const;

describe('StaffPolicy', () => {
  it('mọi quyền của StaffPolicy đều có trong bảng', () => {
    // `manageRole` nhận thêm vai trò đích nên có test riêng bên dưới.
    const abilities = Object.getOwnPropertyNames(StaffPolicy.prototype).filter(
      (name) => name !== 'constructor' && name !== 'manageRole',
    );
    expect(abilities.sort()).toEqual(Object.keys(TABLE).sort());
  });

  it.each(Object.entries(TABLE))('%s: chỉ %j', (ability, allowed) => {
    const check = (user: StaffUser | null) =>
      policy[ability as keyof typeof TABLE](user);
    expect(STAFF_ROLES.filter((role) => check(as(role)))).toEqual(allowed);
    expect(check(null)).toBe(false);
  });

  it('chủ quản lý mọi vai trò, quản lý chỉ quản lý lễ tân', () => {
    const manageable = (actor: StaffRole) =>
      STAFF_ROLES.filter((role) => policy.manageRole(as(actor), role));
    expect(manageable('owner')).toEqual(STAFF_ROLES);
    expect(manageable('manager')).toEqual(['receptionist']);
    expect(manageable('receptionist')).toEqual([]);
    expect(manageable('accountant')).toEqual([]);
  });

  it('quyền duyệt Chủ cấp riêng chỉ mở đúng quyền đó, không mở cấp quyền', () => {
    const abilities = {
      approve_payments: 'approvePayments',
      approve_channel_bookings: 'approveChannelBookings',
    } as const;
    for (const role of STAFF_ROLES.filter((r) => r !== 'owner')) {
      for (const granted of STAFF_PERMISSIONS) {
        const user = as(role, [granted]);
        for (const [permission, ability] of Object.entries(abilities)) {
          expect(policy[ability](user)).toBe(permission === granted);
        }
        expect(policy.grantApprovals(user)).toBe(false);
        expect(policy.viewAuditLog(user)).toBe(false);
        expect(policy.deleteStayGuests(user)).toBe(false);
        expect(policy.viewRawEmails(user)).toBe(false);
      }
    }
  });
});

// Mục 11, "Quyền duyệt cấp riêng": Chủ luôn có, mặc định không ai khác có.
describe('StaffPolicy.approveChannelBookings', () => {
  const others = STAFF_ROLES.filter((r) => r !== 'owner');
  const check = vi.fn((user: StaffUser | null) =>
    policy.approveChannelBookings(user),
  );

  it('mặc định chỉ Chủ, kể cả khi thiếu hoặc sai dạng danh sách quyền', () => {
    expect(check(as('owner'))).toBe(true);
    expect(check({ role: 'owner' } as StaffUser)).toBe(true);
    for (const role of others) {
      expect(check(as(role))).toBe(false);
      expect(check({ role } as StaffUser)).toBe(false);
      expect(
        check({
          role,
          permissions: 'approve_channel_bookings',
        } as unknown as StaffUser),
      ).toBe(false);
    }
    expect(check(null)).toBe(false);
  });

  it('cấp approve_channel_bookings thì được, quyền khác không mở', () => {
    for (const role of others) {
      const user = as(role, ['approve_channel_bookings']);
      expect(check(user)).toBe(true);
      expect(policy.approvePayments(user)).toBe(false);
      expect(policy.grantApprovals(user)).toBe(false);
      expect(check(as(role, ['approve_payments']))).toBe(false);
    }
  });

  it('thu quyền thì bị chặn, Chủ vẫn giữ', () => {
    for (const role of others) {
      const user = as(role, ['approve_payments', 'approve_channel_bookings']);
      expect(check(user)).toBe(true);
      user.permissions = user.permissions.filter(
        (p) => p !== 'approve_channel_bookings',
      );
      expect(check(user)).toBe(false);
      expect(policy.approvePayments(user)).toBe(true);
    }
    expect(check(as('owner', []))).toBe(true);
  });
});
