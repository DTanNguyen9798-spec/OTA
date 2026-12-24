import {
  Injectable,
  Logger,
  OnApplicationBootstrap,
  OnModuleDestroy,
} from '@nestjs/common';
import { IntakeService } from './intake.service.js';
import { errorCode, sleep } from './intake.worker.js';

const PURGE_EVERY_MS = 60 * 60_000;

/**
 * Xoá thư gốc quá 30 ngày: một lần lúc khởi động rồi mỗi giờ. Tách khỏi IntakeWorker để vẫn
 * chạy khi hộp thư chưa cấu hình, đã gỡ cấu hình hoặc đang kẹt.
 */
@Injectable()
export class RawEmailPurgeWorker
  implements OnApplicationBootstrap, OnModuleDestroy
{
  private readonly logger = new Logger(RawEmailPurgeWorker.name);
  private readonly stopping = new AbortController();
  private loop?: Promise<void>;

  constructor(private readonly intake: IntakeService) {}

  onApplicationBootstrap(): void {
    this.loop = this.run();
  }

  async onModuleDestroy(): Promise<void> {
    this.stopping.abort();
    await this.loop;
  }

  private async run(): Promise<void> {
    const { signal } = this.stopping;
    while (!signal.aborted) {
      try {
        const count = await this.intake.purgeExpiredRaw();
        if (count > 0) this.logger.log(`Da xoa ${count} thu goc qua han`);
      } catch (error) {
        this.logger.error(`Khong xoa duoc thu goc: ${errorCode(error)}`);
      }
      await sleep(PURGE_EVERY_MS, signal);
    }
  }
}
