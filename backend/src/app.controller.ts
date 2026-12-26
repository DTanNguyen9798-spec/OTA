import {
  Controller,
  Get,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import { Public } from '@nestjs/authentication';
import { DatabaseService } from './database/database.service.js';

@Public()
@Controller()
export class AppController {
  private readonly logger = new Logger(AppController.name);

  constructor(private readonly database: DatabaseService) {}

  /** Máy chủ còn chạy. Không gọi database: mất database thì khởi động lại cũng không giúp gì. */
  @Get('health')
  health(): { status: string } {
    return { status: 'ok' };
  }

  /** Nhận đơn được: gọi thử database, hỏng thì 503. Dùng cho công cụ giám sát bên ngoài. */
  @Get('ready')
  async ready(): Promise<{ status: string }> {
    try {
      await this.database.query('SELECT 1');
    } catch (error) {
      this.logger.error(
        `Database không trả lời: ${error instanceof Error ? error.name : 'lỗi lạ'}`,
      );
      throw new ServiceUnavailableException(
        'Máy chủ chưa kết nối được database',
      );
    }
    return { status: 'ok' };
  }
}
