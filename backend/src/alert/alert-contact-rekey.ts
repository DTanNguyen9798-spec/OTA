import type { FieldCrypto } from '../crypto/field-crypto.js';
import type { DatabaseService } from '../database/database.service.js';
import { alertContactContext } from './alert-contact.service.js';

/**
 * Mã hoá lại số nhận tin bằng khoá mới nhất, để sau đó bỏ được khoá cũ khỏi
 * `FIELD_ENCRYPTION_KEYS`.
 *
 * An toàn khi chạy lại và khi dừng giữa chừng: mỗi dòng ghi bằng một câu UPDATE riêng, chỉ ghi
 * khi bản mã vẫn là bản đã đọc (dòng bị xoá hay đổi trong lúc chạy thì bỏ qua). Dòng chưa tới
 * lượt vẫn giải mã được bằng khoá cũ, nên chỉ bỏ khoá cũ khi `remaining` không còn phiên bản cũ.
 * Không trả, không ghi log số điện thoại hay bản mã; chỉ trả id dòng và số lượng.
 */
export interface RekeyOptions {
  /** Chỉ đếm, không ghi. */
  dryRun?: boolean;
  batchSize?: number;
}

export interface RekeyResult {
  /** Phiên bản khoá đang dùng để mã hoá. */
  activeVersion: number;
  /** Số dòng đang dùng đã đọc. */
  scanned: number;
  /** Đã mã hoá lại (dryRun: số dòng sẽ mã hoá lại). */
  reencrypted: number;
  /** Bị xoá hay đổi trong lúc chạy, không ghi đè. */
  skipped: number;
  /** Id các dòng không giải mã được (thiếu khoá cũ, bản mã hỏng). */
  failed: string[];
  /** Số dòng đang dùng theo phiên bản khoá, đếm sau khi chạy. */
  remaining: Record<string, number>;
}

interface Row {
  id: string;
  hotelId: string;
  sealed: string;
}

const DEFAULT_BATCH = 100;

export async function rekeyAlertContacts(
  db: Pick<DatabaseService, 'query'>,
  crypto: FieldCrypto,
  options: RekeyOptions = {},
): Promise<RekeyResult> {
  const activeVersion = crypto.activeKeyVersion;
  if (activeVersion === null) {
    throw new Error(`Chua co khoa ma hoa: ${crypto.problem ?? 'khong ro'}`);
  }
  const batchSize = options.batchSize ?? DEFAULT_BATCH;
  const result: RekeyResult = {
    activeVersion,
    scanned: 0,
    reencrypted: 0,
    skipped: 0,
    failed: [],
    remaining: {},
  };

  // Phân trang theo id: dòng mới thêm trong lúc chạy đã dùng khoá mới, bỏ sót cũng không sao.
  let after = '00000000-0000-0000-0000-000000000000';
  for (;;) {
    const rows = await db.query<Row>(
      `SELECT id, hotel_id AS "hotelId", phone_encrypted AS "sealed"
       FROM alert_contacts WHERE is_active AND id > $1 ORDER BY id LIMIT $2`,
      [after, batchSize],
    );
    if (rows.length === 0) break;
    after = rows[rows.length - 1].id;

    for (const row of rows) {
      result.scanned++;
      if (!crypto.needsReencrypt(row.sealed)) continue;
      const context = alertContactContext(row.hotelId, row.id);
      let resealed: string;
      try {
        const phone = crypto.decrypt(row.sealed, context);
        resealed = crypto.encrypt(phone, context);
        // Đọc lại bản mã mới trước khi ghi: sai thì giữ nguyên bản cũ.
        if (crypto.decrypt(resealed, context) !== phone) throw new Error();
      } catch {
        result.failed.push(row.id);
        continue;
      }
      if (options.dryRun) {
        result.reencrypted++;
        continue;
      }
      const updated = await db.query<{ id: string }>(
        `UPDATE alert_contacts SET phone_encrypted = $3
         WHERE id = $1 AND hotel_id = $2 AND is_active AND phone_encrypted = $4
         RETURNING id`,
        [row.id, row.hotelId, resealed, row.sealed],
      );
      if (updated.length === 1) result.reencrypted++;
      else result.skipped++;
    }
  }

  // Chỉ lấy số phiên bản để đếm, không đọc bản mã ra.
  const counts = await db.query<{ version: string | null; n: number }>(
    `SELECT substring(phone_encrypted from '^v([0-9]+)\\.') AS version, count(*)::int AS n
     FROM alert_contacts WHERE is_active GROUP BY 1`,
  );
  for (const { version, n } of counts) {
    const key = version === null ? 'khong_ro' : String(Number(version));
    result.remaining[key] = (result.remaining[key] ?? 0) + n;
  }
  return result;
}

/** Còn dòng nào chưa dùng khoá mới nhất không (chưa được bỏ khoá cũ). */
export function hasOldKeyRows(result: RekeyResult): boolean {
  return Object.keys(result.remaining).some(
    (version) => version !== String(result.activeVersion),
  );
}

export const REKEY_USAGE = 'Cach dung: npm run alert:rekey -- [--dry-run]';

/**
 * Đọc tham số lệnh. `npm run alert:rekey --dry-run` (thiếu `--`) thì npm nuốt cờ, chỉ để lại
 * `npm_config_dry_run`: vẫn coi là chạy thử để không lỡ ghi thật. Tham số lạ thì từ chối.
 */
export function parseRekeyArgs(
  argv: readonly string[],
  env: NodeJS.ProcessEnv = process.env,
): { dryRun: boolean } | { error: string } {
  const unknown = argv.filter((arg) => arg !== '--dry-run');
  if (unknown.length > 0) return { error: REKEY_USAGE };
  const npmFlag = env.npm_config_dry_run;
  const viaNpm = npmFlag !== undefined && npmFlag !== '' && npmFlag !== 'false';
  return { dryRun: argv.includes('--dry-run') || viaNpm };
}
