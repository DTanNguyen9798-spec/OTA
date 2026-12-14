import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { runner } from 'node-pg-migrate';
import pg from 'pg';

const root = join(import.meta.dirname, '..', '..');

export interface TestDatabase {
  url: string;
  pool: pg.Pool;
  /** Xoá mọi khách sạn và dữ liệu liên quan. */
  clear(): Promise<void>;
  drop(): Promise<void>;
}

/** Tạo database tạm trên PostgreSQL thật, chạy migration, và xoá khi gọi `drop()`. */
export async function createTestDatabase(): Promise<TestDatabase> {
  if (!process.env.DATABASE_URL && existsSync(join(root, '.env'))) {
    process.loadEnvFile(join(root, '.env'));
  }
  const baseUrl = process.env.DATABASE_URL;
  if (!baseUrl) throw new Error('Thieu DATABASE_URL');

  const name = `ota_test_${process.pid}_${Date.now()}`;
  const admin = new pg.Client({ connectionString: baseUrl });
  await admin.connect();
  await admin.query(`CREATE DATABASE ${name}`);

  const url = new URL(baseUrl);
  url.pathname = `/${name}`;
  const pool = new pg.Pool({ connectionString: url.toString() });
  const drop = async () => {
    await pool.end();
    // Không dùng WITH (FORCE): nó cắt ngang kết nối đang đóng, gây lỗi không ai bắt và
    // Vitest in cả mật khẩu ra log. PostgreSQL tự chờ tối đa 5 giây cho kết nối đóng hết.
    await admin.query(`DROP DATABASE IF EXISTS ${name}`);
    await admin.end();
  };

  // Nhật ký chặn TRUNCATE ở bản thật; chỉ database tạm này mới được gỡ chặn để dọn dữ liệu.
  const clear = async () => {
    await pool.query(`
      ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
      TRUNCATE hotels CASCADE;
      ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
  };

  try {
    // up -> down -> up: kiểm tra luôn phần Down Migration.
    for (const direction of ['up', 'down', 'up'] as const) {
      await runner({
        databaseUrl: url.toString(),
        dir: join(root, 'db', 'migrations'),
        migrationsTable: 'pgmigrations',
        direction,
        count: Infinity,
        log: () => {},
      });
    }
  } catch (error) {
    await drop();
    throw error;
  }
  return { url: url.toString(), pool, clear, drop };
}
