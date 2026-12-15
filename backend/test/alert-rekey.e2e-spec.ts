import { randomBytes, randomUUID } from 'node:crypto';
import pg from 'pg';
import {
  hasOldKeyRows,
  rekeyAlertContacts,
} from '../src/alert/alert-contact-rekey.js';
import { alertContactContext } from '../src/alert/alert-contact.service.js';
import { FieldCrypto } from '../src/crypto/field-crypto.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Khoá giả chỉ sống trong test này.
const newKey = () => randomBytes(32).toString('base64');
const KEY1 = `1:${newKey()}`;
const KEY2 = `2:${newKey()}`;
const OLD = new FieldCrypto(KEY1);
const ROTATED = new FieldCrypto(`${KEY2},${KEY1}`);
const ONLY_NEW = new FieldCrypto(KEY2);

let database: TestDatabase;
let pool: pg.Pool;
let hotelId: string;
let staffId: string;

type Db = Parameters<typeof rekeyAlertContacts>[0];
const db: Db = {
  query: async (sql: string, params?: unknown[]) =>
    (await pool.query(sql, params)).rows,
} as Db;

const phoneOf = (i: number) => `0901234${String(i).padStart(3, '0')}`;

async function addContact(i: number, crypto = OLD): Promise<string> {
  const id = randomUUID();
  const phone = phoneOf(i);
  await pool.query(
    `INSERT INTO alert_contacts (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
     VALUES ($1, $2, $3, $4, $5, $6)`,
    [
      id,
      hotelId,
      `So ${i}`,
      crypto.encrypt(phone, alertContactContext(hotelId, id)),
      phone.slice(-3),
      staffId,
    ],
  );
  return id;
}

async function sealedOf(id: string): Promise<string | null> {
  const { rows } = await pool.query<{ sealed: string | null }>(
    'SELECT phone_encrypted AS sealed FROM alert_contacts WHERE id = $1',
    [id],
  );
  return rows[0].sealed;
}

const read = async (id: string, crypto: FieldCrypto) =>
  crypto.decrypt((await sealedOf(id))!, alertContactContext(hotelId, id));

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
  );
  hotelId = rows[0].id;
  const staff = await pool.query<{ id: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, 'CHU', 'CHU', 'owner', 'x', false) RETURNING id`,
    [hotelId],
  );
  staffId = staff.rows[0].id;
}, 60_000);

afterAll(async () => {
  await database?.drop();
});

beforeEach(async () => {
  await pool.query('DELETE FROM alert_contacts');
});

describe('ma hoa lai so nhan tin', () => {
  it('chuyen het sang khoa moi, bo khoa cu van doc duoc, chay lai khong doi gi', async () => {
    const ids = [];
    for (let i = 0; i < 5; i++) ids.push(await addContact(i));
    const fresh = await addContact(9, ROTATED);
    const freshSealed = await sealedOf(fresh);

    const first = await rekeyAlertContacts(db, ROTATED, { batchSize: 2 });
    expect(first).toMatchObject({
      activeVersion: 2,
      scanned: 6,
      reencrypted: 5,
      skipped: 0,
      failed: [],
      remaining: { '2': 6 },
    });
    expect(hasOldKeyRows(first)).toBe(false);
    for (const [i, id] of ids.entries()) {
      expect(await sealedOf(id)).toMatch(/^v2\./);
      expect(await read(id, ONLY_NEW)).toBe(phoneOf(i));
    }
    // Dòng đã dùng khoá mới thì không ghi lại.
    expect(await sealedOf(fresh)).toBe(freshSealed);

    const before = await Promise.all(ids.map(sealedOf));
    const again = await rekeyAlertContacts(db, ROTATED);
    expect(again).toMatchObject({ reencrypted: 0, failed: [] });
    expect(await Promise.all(ids.map(sealedOf))).toEqual(before);
  });

  it('ket qua khong chua so hay ban ma', async () => {
    const id = await addContact(1);
    const sealed = (await sealedOf(id))!;
    const text = JSON.stringify(await rekeyAlertContacts(db, ROTATED));
    expect(text).not.toContain(phoneOf(1));
    expect(text).not.toContain(sealed.slice(3, 20));
    expect(text).not.toContain((await sealedOf(id))!.slice(3, 20));
  });

  it('dry-run khong ghi', async () => {
    const id = await addContact(1);
    const sealed = await sealedOf(id);
    const result = await rekeyAlertContacts(db, ROTATED, { dryRun: true });
    expect(result).toMatchObject({ reencrypted: 1, remaining: { '1': 1 } });
    expect(hasOldKeyRows(result)).toBe(true);
    expect(await sealedOf(id)).toBe(sealed);
  });

  it('loi giua chung: dong da ghi va chua ghi deu doc duoc, chay lai thi xong', async () => {
    const ids = [];
    for (let i = 0; i < 4; i++) ids.push(await addContact(i));
    let updates = 0;
    const flaky = {
      query: (sql: string, params?: unknown[]) => {
        if (sql.includes('UPDATE') && ++updates === 3) {
          return Promise.reject(new Error('mat ket noi'));
        }
        return db.query(sql, params);
      },
    } as Db;
    await expect(rekeyAlertContacts(flaky, ROTATED)).rejects.toThrow(
      'mat ket noi',
    );
    const versions = (await Promise.all(ids.map(sealedOf))).map((s) =>
      s!.slice(0, 2),
    );
    expect(versions.sort()).toEqual(['v1', 'v1', 'v2', 'v2']);
    for (const [i, id] of ids.entries()) {
      expect(await read(id, ROTATED)).toBe(phoneOf(i));
    }

    const rerun = await rekeyAlertContacts(db, ROTATED);
    expect(rerun).toMatchObject({ reencrypted: 2, remaining: { '2': 4 } });
    for (const [i, id] of ids.entries()) {
      expect(await read(id, ONLY_NEW)).toBe(phoneOf(i));
    }
  });

  it('dong bi xoa trong luc chay thi bo qua, khong ghi lai ban ma', async () => {
    const id = await addContact(1);
    const racing = {
      query: async (sql: string, params?: unknown[]) => {
        if (sql.includes('UPDATE')) {
          await pool.query(
            `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
               removed_at = now(), removed_by = $2 WHERE id = $1`,
            [id, staffId],
          );
        }
        return db.query(sql, params);
      },
    } as Db;
    const result = await rekeyAlertContacts(racing, ROTATED);
    expect(result).toMatchObject({
      reencrypted: 0,
      skipped: 1,
      remaining: {},
    });
    expect(await sealedOf(id)).toBeNull();
  });

  it('thieu khoa cu thi bao id dong loi, giu nguyen ban ma', async () => {
    const id = await addContact(1);
    const ok = await addContact(2, ONLY_NEW);
    const sealed = await sealedOf(id);
    const result = await rekeyAlertContacts(db, ONLY_NEW);
    expect(result).toMatchObject({
      reencrypted: 0,
      failed: [id],
      remaining: { '1': 1, '2': 1 },
    });
    expect(hasOldKeyRows(result)).toBe(true);
    expect(await sealedOf(id)).toBe(sealed);
    expect(await read(ok, ONLY_NEW)).toBe(phoneOf(2));
  });

  it('ban ma bi chep sang dong khac thi khong ma hoa lai', async () => {
    const a = await addContact(1);
    const b = await addContact(2);
    await pool.query(
      `UPDATE alert_contacts SET phone_encrypted =
         (SELECT phone_encrypted FROM alert_contacts WHERE id = $1) WHERE id = $2`,
      [a, b],
    );
    const result = await rekeyAlertContacts(db, ROTATED);
    expect(result.failed).toEqual([b]);
    expect(result.reencrypted).toBe(1);
  });

  it('chua co khoa thi khong chay', async () => {
    await expect(
      rekeyAlertContacts(db, new FieldCrypto(undefined)),
    ).rejects.toThrow('Chua co khoa');
  });
});
