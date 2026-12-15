import { FieldCrypto } from '../crypto/field-crypto.js';
import { DatabaseService } from '../database/database.service.js';
import {
  hasOldKeyRows,
  parseRekeyArgs,
  rekeyAlertContacts,
} from './alert-contact-rekey.js';

// npm run alert:rekey -- [--dry-run]   (có `--` để npm chuyển cờ cho lệnh)
// Xoay khoá: thêm khoá mới (số lớn hơn) vào FIELD_ENCRYPTION_KEYS, giữ khoá cũ, khởi động lại
// máy chủ, chạy lệnh này tới khi báo xong, rồi mới bỏ khoá cũ. Không in số hay khoá.
const parsed = parseRekeyArgs(process.argv.slice(2));

if ('error' in parsed) {
  console.error(parsed.error);
  process.exitCode = 1;
} else {
  const { dryRun } = parsed;
  const crypto = FieldCrypto.fromEnv();
  if (!crypto.available) {
    console.error(`Khong chay duoc: ${crypto.problem ?? 'thieu khoa'}`);
    process.exitCode = 1;
  } else {
    const db = new DatabaseService();
    try {
      const result = await rekeyAlertContacts(db, crypto, { dryRun });
      const remaining = Object.entries(result.remaining)
        .map(([version, n]) => `v${version}: ${n}`)
        .join(', ');
      console.log(
        `${dryRun ? 'Chay thu, khong ghi. ' : ''}Khoa dang dung: v${result.activeVersion}. ` +
          `Da doc ${result.scanned}, ${dryRun ? 'se ma hoa lai' : 'da ma hoa lai'} ${result.reencrypted}, ` +
          `bo qua vi doi trong luc chay ${result.skipped}, loi ${result.failed.length}.`,
      );
      console.log(`So dang dung theo khoa: ${remaining || 'khong co'}.`);
      if (result.failed.length > 0) {
        // Id dòng không phải dữ liệu riêng tư; không in bản mã.
        console.error(
          `Khong giai ma duoc ${result.failed.length} dong (thieu khoa cu hoac ban ma hong): ${result.failed.join(', ')}`,
        );
      }
      if (result.failed.length > 0) {
        console.error('Chua bo duoc khoa cu. Sua loi roi chay lai lenh nay.');
        process.exitCode = 1;
      } else if (hasOldKeyRows(result)) {
        console.error(
          dryRun
            ? 'Con so dung khoa cu: chay lai khong co --dry-run.'
            : 'Con so dung khoa cu (bi doi trong luc chay): chay lai lenh nay.',
        );
        if (!dryRun) process.exitCode = 1;
      } else {
        console.log('Xong: co the bo khoa cu khoi FIELD_ENCRYPTION_KEYS.');
      }
    } catch (error) {
      // DatabaseService đã bỏ phần detail (chứa nguyên dòng) khỏi lỗi PostgreSQL.
      console.error(error instanceof Error ? error.message : 'Loi khong ro');
      process.exitCode = 1;
    } finally {
      await db.onApplicationShutdown();
    }
  }
}
