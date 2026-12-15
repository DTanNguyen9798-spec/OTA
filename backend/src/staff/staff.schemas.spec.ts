import {
  auditQuerySchema,
  changePasswordSchema,
  createStaffSchema,
  idSchema,
  loginSchema,
  ownerSchema,
  updateStaffSchema,
} from './staff.schemas.js';

const UUID = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';

describe('idSchema', () => {
  it('chuan hoa uuid viet hoa ve chu thuong', () => {
    expect(idSchema.parse(UUID.toUpperCase())).toBe(UUID);
  });

  it.each(['', 'abc', '3f2504e0-4f89-41d3-9a0c-0305e82c330', `${UUID}x`])(
    'tu choi %j',
    (input) => {
      expect(idSchema.safeParse(input).success).toBe(false);
    },
  );
});

describe('loginSchema', () => {
  const valid = { hotelCode: 'ks01', staffCode: ' le01 ', password: 'x' };

  it('cat khoang trang va viet hoa ma', () => {
    expect(loginSchema.parse(valid)).toEqual({
      hotelCode: 'KS01',
      staffCode: 'LE01',
      password: 'x',
    });
  });

  it('chuan hoa mat khau ve NFC de hai cach go cung mot chu khop nhau', () => {
    const nfd = 'Mật khẩu'.normalize('NFD');
    const parsed = loginSchema.parse({ ...valid, password: nfd });
    expect(parsed.password).toBe('Mật khẩu'.normalize('NFC'));
    expect(parsed.password).not.toBe(nfd);
  });

  it.each([
    ['qua ngan', 'A'],
    ['qua dai', 'A'.repeat(17)],
    ['bat dau bang so', '1ABC'],
    ['co ky tu dac biet', 'AB-1'],
    ['co dau', 'KHÁCH'],
  ])('tu choi ma %s', (_label, code) => {
    expect(loginSchema.safeParse({ ...valid, hotelCode: code }).success).toBe(
      false,
    );
  });

  it('nhan ma dai dung 2 va 16 ky tu', () => {
    expect(loginSchema.safeParse({ ...valid, staffCode: 'A1' }).success).toBe(
      true,
    );
    expect(
      loginSchema.safeParse({ ...valid, staffCode: 'A'.repeat(16) }).success,
    ).toBe(true);
  });

  it('tu choi mat khau rong hoac qua 128 ky tu', () => {
    expect(loginSchema.safeParse({ ...valid, password: '' }).success).toBe(
      false,
    );
    expect(
      loginSchema.safeParse({ ...valid, password: 'a'.repeat(129) }).success,
    ).toBe(false);
    expect(
      loginSchema.safeParse({ ...valid, password: 'a'.repeat(128) }).success,
    ).toBe(true);
  });

  it('tu choi truong thua', () => {
    expect(loginSchema.safeParse({ ...valid, hotelId: UUID }).success).toBe(
      false,
    );
  });
});

describe('changePasswordSchema', () => {
  it('mat khau moi phai co it nhat 8 ky tu', () => {
    const short = changePasswordSchema.safeParse({
      currentPassword: 'old',
      newPassword: '1234567',
    });
    expect(short.success).toBe(false);
    expect(short.error?.issues[0]?.message).toBe(
      'Mật khẩu mới phải có ít nhất 8 ký tự',
    );
    expect(
      changePasswordSchema.safeParse({
        currentPassword: 'old',
        newPassword: '12345678',
      }).success,
    ).toBe(true);
  });

  it('dem do dai sau khi chuan hoa NFC', () => {
    // 'ệ' dang NFD dai 3 don vi, NFC chi 1: 7 chu NFD khong duoc tinh thanh 8+.
    const nfd = 'ệệệệệệệ'.normalize('NFD');
    expect(nfd.length).toBeGreaterThanOrEqual(8);
    expect(
      changePasswordSchema.safeParse({
        currentPassword: 'old',
        newPassword: nfd,
      }).success,
    ).toBe(false);
  });

  it('mat khau moi van bi gioi han 128 ky tu', () => {
    expect(
      changePasswordSchema.safeParse({
        currentPassword: 'old',
        newPassword: 'a'.repeat(129),
      }).success,
    ).toBe(false);
  });
});

describe('createStaffSchema', () => {
  it('nhan vai tro hop le va cat ten hien thi', () => {
    expect(
      createStaffSchema.parse({
        code: 'le02',
        displayName: '  Lan  ',
        role: 'receptionist',
      }),
    ).toEqual({ code: 'LE02', displayName: 'Lan', role: 'receptionist' });
  });

  it.each([
    { code: 'LE02', displayName: '   ', role: 'receptionist' },
    { code: 'LE02', displayName: 'a'.repeat(101), role: 'receptionist' },
    { code: 'LE02', displayName: 'Lan', role: 'admin' },
    { code: 'LE02', displayName: 'Lan' },
  ])('tu choi %j', (input) => {
    expect(createStaffSchema.safeParse(input).success).toBe(false);
  });
});

describe('updateStaffSchema', () => {
  it('nhan sua mot truong', () => {
    expect(updateStaffSchema.parse({ isActive: false })).toEqual({
      isActive: false,
    });
  });

  it('tu choi body rong', () => {
    const result = updateStaffSchema.safeParse({});
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe('Không có gì để sửa');
  });

  it('khong cho doi ma nhan vien hay truong la', () => {
    expect(updateStaffSchema.safeParse({ code: 'X1' }).success).toBe(false);
  });

  it('isActive phai la boolean that, khong ep chuoi', () => {
    expect(updateStaffSchema.safeParse({ isActive: 'false' }).success).toBe(
      false,
    );
  });
});

describe('ownerSchema', () => {
  it('hotelId tuy chon va duoc chuan hoa chu thuong', () => {
    const base = { hotelCode: 'ks01', staffCode: 'own1', displayName: 'Chu' };
    expect(ownerSchema.parse(base)).toEqual({
      hotelCode: 'KS01',
      staffCode: 'OWN1',
      displayName: 'Chu',
    });
    expect(
      ownerSchema.parse({ ...base, hotelId: UUID.toUpperCase() }).hotelId,
    ).toBe(UUID);
  });
});

describe('auditQuerySchema', () => {
  it('mac dinh limit 50, ep chuoi query thanh so', () => {
    expect(auditQuerySchema.parse({})).toEqual({ limit: 50 });
    expect(auditQuerySchema.parse({ limit: '10', before: '123' })).toEqual({
      limit: 10,
      before: '123',
    });
  });

  it.each(['0', '201', '1.5', 'abc'])('tu choi limit %s', (limit) => {
    expect(auditQuerySchema.safeParse({ limit }).success).toBe(false);
  });

  it.each(['', '-1', '1e3', '1'.repeat(19)])('tu choi before %j', (before) => {
    expect(auditQuerySchema.safeParse({ before }).success).toBe(false);
  });
});
