// Lệnh chạy trên máy chủ: hotel:create, staff:owner, platform:admin, alert:rekey. Nạp thẳng file lệnh
// với process.argv giả, chạy trên database tạm.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { alertContactContext } from '../src/alert/alert-contact.service.js';
import { FIELD_KEYS_ENV, FieldCrypto } from '../src/crypto/field-crypto.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const COMMANDS = {
  hotel: () => import('../src/platform/hotel-create.cli.js'),
  owner: () => import('../src/staff/owner.cli.js'),
  platform: () => import('../src/platform/platform-admin.cli.js'),
  rekey: () => import('../src/alert/rekey.cli.js'),
};

let database: TestDatabase;
let hotelId: string;
const originalArgv = process.argv;
const originalUrl = process.env.DATABASE_URL;
const originalKeys = process.env[FIELD_KEYS_ENV];

/** Chạy một lệnh, trả về những gì nó in ra và mã thoát. */
async function run(command: keyof typeof COMMANDS, ...args: string[]) {
  const out: string[] = [];
  const err: string[] = [];
  const log = vi.spyOn(console, 'log').mockImplementation((...parts) => {
    out.push(parts.join(' '));
  });
  const error = vi.spyOn(console, 'error').mockImplementation((...parts) => {
    err.push(parts.join(' '));
  });
  process.argv = ['node', 'cli', ...args];
  process.exitCode = undefined;
  // File lệnh chạy ngay khi được nạp: phải nạp lại mỗi lần.
  vi.resetModules();
  try {
    await COMMANDS[command]();
    return {
      out: out.join('\n'),
      err: err.join('\n'),
      failed: process.exitCode === 1,
    };
  } finally {
    process.argv = originalArgv;
    process.exitCode = undefined;
    log.mockRestore();
    error.mockRestore();
  }
}

const rows = async <T extends Record<string, unknown>>(
  sql: string,
  params: unknown[] = [],
) => (await database.pool.query<T>(sql, params)).rows;

beforeAll(async () => {
  database = await createTestDatabase();
  process.env.DATABASE_URL = database.url;
  const [hotel] = await rows<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
  );
  hotelId = hotel.id;
}, 60_000);

afterAll(async () => {
  process.env.DATABASE_URL = originalUrl;
  if (originalKeys === undefined) delete process.env[FIELD_KEYS_ENV];
  else process.env[FIELD_KEYS_ENV] = originalKeys;
  await database?.drop();
});

describe('npm run hotel:create', () => {
  const hotels = () =>
    rows<{ code: string; name: string }>(
      'SELECT code, name FROM hotels ORDER BY code',
    );
  const audits = () =>
    rows(
      `SELECT actor_id, target_id, details FROM platform_audit_log
       WHERE action = 'hotel.created'`,
    );

  it('thieu, sai hoac thua tham so thi in cach dung, khong tao gi', async () => {
    for (const args of [[], ['KSM'], ['1KS', 'M'], ['KSM', 'Khach', 'san']]) {
      const result = await run('hotel', ...args);
      expect(result.failed).toBe(true);
      expect(result.err).toContain('Cach dung');
    }
    expect(await hotels()).toEqual([{ code: 'KSA', name: 'A' }]);
  });

  it('ma da co (ke ca go chu thuong) thi bao loi, khong ghi de', async () => {
    const result = await run('hotel', 'ksa', 'Ten khac');
    expect(result.failed).toBe(true);
    expect(result.out).toBe('');
    expect(result.err).toContain('đã có');
    expect(await hotels()).toEqual([{ code: 'KSA', name: 'A' }]);
    expect(await audits()).toEqual([]);
  });

  it('tao khach san, ghi nhat ky, khong tao tai khoan', async () => {
    const result = await run('hotel', 'KSM', 'Khách sạn mới');
    expect(result.failed).toBe(false);
    expect(result.out).toContain('Da tao khach san KSM');
    const [created] = await rows<{ id: string; name: string }>(
      `SELECT id, name FROM hotels WHERE code = 'KSM'`,
    );
    expect(created.name).toBe('Khách sạn mới');
    expect(await audits()).toEqual([
      {
        actor_id: null,
        target_id: created.id,
        details: {
          source: 'server_command',
          code: 'KSM',
          name: 'Khách sạn mới',
        },
      },
    ]);
    expect(
      await rows('SELECT 1 FROM staff WHERE hotel_id = $1', [created.id]),
    ).toEqual([]);
  }, 60_000);
});

describe('npm run staff:owner', () => {
  const PASSWORD = /phai doi khi dang nhap: (\S+)/;
  const owner = () =>
    rows<{
      role: string;
      hash: string;
      mustChange: boolean;
      isActive: boolean;
    }>(
      `SELECT role, password_hash AS hash, must_change_password AS "mustChange",
         is_active AS "isActive" FROM staff WHERE hotel_id = $1 AND code = 'CHU'`,
      [hotelId],
    );

  it('thieu tham so thi in cach dung, khong tao gi', async () => {
    const result = await run('owner', 'KSA', 'CHU');
    expect(result.failed).toBe(true);
    expect(result.err).toContain('Cach dung');
    expect(await owner()).toEqual([]);
  });

  it('khong co khach san mang ma do thi bao loi, khong in mat khau', async () => {
    const result = await run('owner', 'KHONGCO', 'CHU', 'Chu A');
    expect(result.failed).toBe(true);
    expect(result.out).toBe('');
    expect(await owner()).toEqual([]);
  });

  it('tao chu, roi cap lai mat khau; database chi giu ban bam', async () => {
    const first = await run('owner', 'KSA', 'CHU', 'Chu A');
    expect(first.failed).toBe(false);
    expect(first.out).toContain('Da tao chu khach san');
    const password = PASSWORD.exec(first.out)![1];
    const [created] = await owner();
    expect(created).toMatchObject({
      role: 'owner',
      mustChange: true,
      isActive: true,
    });
    expect(created.hash).not.toContain(password);

    await database.pool.query(
      `UPDATE staff SET is_active = false, must_change_password = false
       WHERE hotel_id = $1`,
      [hotelId],
    );
    const second = await run('owner', 'KSA', 'CHU', 'Chu A');
    expect(second.failed).toBe(false);
    expect(second.out).toContain('Da dat lai mat khau');
    expect(PASSWORD.exec(second.out)![1]).not.toBe(password);
    const [reset] = await owner();
    expect(reset).toMatchObject({ mustChange: true, isActive: true });
    expect(reset.hash).not.toBe(created.hash);
  }, 60_000);
});

describe('npm run platform:admin', () => {
  const sessions = () =>
    rows<{ hash: Buffer; revoked: boolean }>(
      `SELECT token_hash AS hash, revoked_at IS NOT NULL AS revoked
       FROM platform_admin_sessions ORDER BY revoked_at NULLS LAST`,
    );
  const tokenOf = (out: string) => /^pa_\S+$/m.exec(out)![0];
  const sha256 = (value: string) => createHash('sha256').update(value).digest();

  it('tham so sai thi in cach dung, khong tao gi', async () => {
    for (const args of [[], ['xoa', 'AD1'], ['grant', 'AD1']]) {
      const result = await run('platform', ...args);
      expect(result.failed).toBe(true);
      expect(result.err).toContain('Cach dung');
    }
    expect(await rows('SELECT 1 FROM platform_admins')).toEqual([]);
  });

  it('grant lan hai thu hoi token cu; revoke dang xuat het', async () => {
    const first = await run('platform', 'grant', 'AD1', 'Quan tri');
    expect(first.failed).toBe(false);
    expect(first.out).toContain('Da tao');
    const second = await run('platform', 'grant', 'AD1', 'Quan tri');
    expect(second.out).toContain('Da cap lai');

    const stored = await sessions();
    expect(stored.map((s) => s.revoked)).toEqual([true, false]);
    expect(stored[0].hash).toEqual(sha256(tokenOf(first.out)));
    expect(stored[1].hash).toEqual(sha256(tokenOf(second.out)));

    const revoked = await run('platform', 'revoke', 'AD1');
    expect(revoked.failed).toBe(false);
    expect(revoked.out).toContain('dang xuat 1 phien');
    expect((await sessions()).every((s) => s.revoked)).toBe(true);
    expect(await rows('SELECT is_active FROM platform_admins')).toEqual([
      { is_active: false },
    ]);
  }, 60_000);

  it('revoke ma khong ton tai thi thoat loi', async () => {
    const result = await run('platform', 'revoke', 'KHONGCO');
    expect(result.failed).toBe(true);
    expect(result.out).toBe('');
    expect(result.err).not.toBe('');
  });
});

describe('npm run alert:rekey', () => {
  // Khoá giả chỉ sống trong test này.
  const KEY1 = `1:${randomBytes(32).toString('base64')}`;
  const KEY2 = `2:${randomBytes(32).toString('base64')}`;
  const PHONE = '0901234567';
  const id = randomUUID();
  let original: string;

  const sealed = async () =>
    (
      await rows<{ sealed: string }>(
        'SELECT phone_encrypted AS sealed FROM alert_contacts WHERE id = $1',
        [id],
      )
    )[0].sealed;

  /** Không bao giờ in số, bản mã hay khoá. */
  const expectNoSecrets = (result: { out: string; err: string }) => {
    const text = `${result.out}\n${result.err}`;
    for (const secret of [PHONE, original, KEY1.slice(2), KEY2.slice(2)]) {
      expect(text).not.toContain(secret);
    }
  };

  beforeAll(async () => {
    const [staff] = await rows<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, 'NV1', 'NV1', 'owner', 'x', false) RETURNING id`,
      [hotelId],
    );
    original = new FieldCrypto(KEY1).encrypt(
      PHONE,
      alertContactContext(hotelId, id),
    );
    await database.pool.query(
      `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
       VALUES ($1, $2, 'So 1', $3, '567', $4)`,
      [id, hotelId, original, staff.id],
    );
  });

  it('tham so la hoac thieu khoa thi khong dung toi database', async () => {
    process.env[FIELD_KEYS_ENV] = `${KEY2},${KEY1}`;
    const typo = await run('rekey', '--dryrun');
    expect(typo.failed).toBe(true);

    delete process.env[FIELD_KEYS_ENV];
    const noKey = await run('rekey');
    expect(noKey.failed).toBe(true);
    expect(noKey.err).toContain('Khong chay duoc');
    expect(await sealed()).toBe(original);
    expectNoSecrets(typo);
    expectNoSecrets(noKey);
  });

  it('thieu khoa cu: thoat loi, neu id dong, giu nguyen ban ma', async () => {
    process.env[FIELD_KEYS_ENV] = KEY2;
    const result = await run('rekey');
    expect(result.failed).toBe(true);
    expect(result.err).toContain(id);
    expect(result.err).toContain('Chua bo duoc khoa cu');
    expect(await sealed()).toBe(original);
    expectNoSecrets(result);
  });

  it('dry-run chi dem; chay that thi ghi va bao bo duoc khoa cu', async () => {
    process.env[FIELD_KEYS_ENV] = `${KEY2},${KEY1}`;
    const dry = await run('rekey', '--dry-run');
    expect(dry.failed).toBe(false);
    expect(dry.out).toContain('Chay thu');
    expect(dry.err).toContain('khong co --dry-run');
    expect(await sealed()).toBe(original);

    const real = await run('rekey');
    expect(real.failed).toBe(false);
    expect(real.out).toContain('Xong');
    expect(await sealed()).toMatch(/^v2\./);
    expect(
      new FieldCrypto(KEY2).decrypt(
        await sealed(),
        alertContactContext(hotelId, id),
      ),
    ).toBe(PHONE);
    expectNoSecrets(dry);
    expectNoSecrets(real);
  });
});
