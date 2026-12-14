import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import pg from 'pg';

const RETRYABLE = new Set(['40001', '40P01']); // serialization failure, deadlock
const MAX_ATTEMPTS = 3;

// Mạng đứt ngầm thì không bên nào báo lỗi: không có các hạn này, truy vấn chờ mãi mãi.
/** Chờ mở kết nối mới, hoặc chờ pool có kết nối trống. */
const CONNECT_TIMEOUT_MS = 5_000;
/** PostgreSQL tự huỷ câu lệnh (tính cả lúc chờ khoá), kết nối vẫn dùng tiếp được. */
const STATEMENT_TIMEOUT_MS = 4_000;
/** App thôi chờ trả lời. Phải dài hơn STATEMENT_TIMEOUT_MS: tới đây nghĩa là mất kết nối. */
const QUERY_TIMEOUT_MS = 5_000;
/** App mất tích giữa transaction thì PostgreSQL tự huỷ, không giữ khoá booking tới hàng giờ. */
const IDLE_IN_TRANSACTION_MS = 5_000;
const ROLLBACK_TIMEOUT_MS = 1_000;

/** `detail` của PostgreSQL chứa nguyên dòng dữ liệu (có biệt danh khách): không để lọt ra log. */
function withoutRowData(error: unknown): unknown {
  if (error instanceof pg.DatabaseError) error.detail = undefined;
  return error;
}

function rollback(client: pg.PoolClient): Promise<unknown> {
  const query: pg.QueryConfig & { query_timeout: number } = {
    text: 'ROLLBACK',
    query_timeout: ROLLBACK_TIMEOUT_MS,
  };
  return client.query(query);
}

@Injectable()
export class DatabaseService implements OnApplicationShutdown {
  // Pool chỉ kết nối khi có truy vấn đầu tiên.
  private readonly pool = new pg.Pool({
    connectionString: process.env.DATABASE_URL,
    connectionTimeoutMillis: CONNECT_TIMEOUT_MS,
    statement_timeout: STATEMENT_TIMEOUT_MS,
    query_timeout: QUERY_TIMEOUT_MS,
    idle_in_transaction_session_timeout: IDLE_IN_TRANSACTION_MS,
    keepAlive: true,
    keepAliveInitialDelayMillis: 10_000,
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
        // ROLLBACK không được trả lời thì kết nối còn dở transaction: bỏ hẳn, không trả về pool.
        await rollback(client).catch(() => {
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
