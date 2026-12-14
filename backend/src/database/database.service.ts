import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import pg from 'pg';

const RETRYABLE = new Set(['40001', '40P01']); // serialization failure, deadlock
const MAX_ATTEMPTS = 3;

/** `detail` của PostgreSQL chứa nguyên dòng dữ liệu (có biệt danh khách): không để lọt ra log. */
function withoutRowData(error: unknown): unknown {
  if (error instanceof pg.DatabaseError) error.detail = undefined;
  return error;
}

@Injectable()
export class DatabaseService implements OnApplicationShutdown {
  // Pool chỉ kết nối khi có truy vấn đầu tiên.
  private readonly pool = new pg.Pool({
    connectionString: process.env.DATABASE_URL,
  });

  constructor() {
    if (!process.env.DATABASE_URL) {
      console.warn('Thieu DATABASE_URL: moi truy van database se loi');
    }
    // Không có listener thì một kết nối rảnh bị ngắt sẽ làm sập tiến trình.
    this.pool.on('error', (error) => {
      console.error('PostgreSQL: mat ket noi ranh', error.message);
    });
  }

  async query<T extends pg.QueryResultRow>(
    sql: string,
    params: unknown[] = [],
  ): Promise<T[]> {
    try {
      const { rows } = await this.pool.query<T>(sql, params);
      return rows;
    } catch (error) {
      throw withoutRowData(error);
    }
  }

  /** `work` có thể chạy lại khi gặp deadlock, nên không gọi dịch vụ ngoài bên trong. */
  async transaction<T>(work: (tx: pg.PoolClient) => Promise<T>): Promise<T> {
    for (let attempt = 1; ; attempt++) {
      const client = await this.pool.connect();
      let broken = false;
      // Pool chỉ nghe lỗi của kết nối rảnh. Kết nối đang dùng mà đứt, thiếu listener
      // này thì tiến trình sập; câu truy vấn đang chạy vẫn tự báo lỗi như thường.
      const onError = () => {
        broken = true;
      };
      client.on('error', onError);
      try {
        await client.query('BEGIN');
        const result = await work(client);
        await client.query('COMMIT');
        return result;
      } catch (error) {
        await client.query('ROLLBACK').catch(() => {
          broken = true;
        });
        const retryable =
          error instanceof pg.DatabaseError && RETRYABLE.has(error.code ?? '');
        if (!retryable || attempt === MAX_ATTEMPTS) throw withoutRowData(error);
      } finally {
        client.off('error', onError);
        client.release(broken);
      }
    }
  }

  async onApplicationShutdown(): Promise<void> {
    await this.pool.end();
  }
}
