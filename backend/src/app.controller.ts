import {
  Controller,
  Get,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import { Public } from '@nestjs/authentication';
import { DatabaseService } from './database/database.service.js';

// Đường công khai: gọi dồn dập cũng chỉ tốn một truy vấn mỗi giây, không chiếm pool của đơn.
const READY_CACHE_MS = 1_000;

@Public()
@Controller()
export class AppController {
  private readonly logger = new Logger(AppController.name);

  /** Lần gọi thử gần nhất, dùng chung trong READY_CACHE_MS. */
  private probe?: { at: number; result: Promise<boolean> };

  constructor(private readonly database: DatabaseService) {}

  /** Máy chủ còn chạy. Không gọi database: mất database thì khởi động lại cũng không giúp gì. */
  @Get('health')
  health(): { status: string } {
    return { status: 'ok' };
  }

  /** Nhận đơn được: gọi thử database, hỏng thì 503. Dùng cho công cụ giám sát bên ngoài. */
  @Get('ready')
  async ready(): Promise<{ status: string }> {
    const now = performance.now();
    if (!this.probe || now - this.probe.at >= READY_CACHE_MS) {
      this.probe = { at: now, result: this.ping() };
    }
    if (!(await this.probe.result)) {
      throw new ServiceUnavailableException(
        'Máy chủ chưa kết nối được database',
      );
    }
    return { status: 'ok' };
  }

  private async ping(): Promise<boolean> {
    try {
      await this.database.query('SELECT 1');
      return true;
    } catch (error) {
      this.logger.error(
        `Database không trả lời: ${error instanceof Error ? error.name : 'lỗi lạ'}`,
      );
      return false;
    }
  }
}
