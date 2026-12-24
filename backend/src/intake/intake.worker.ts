import {
  Inject,
  Injectable,
  Logger,
  OnApplicationBootstrap,
  OnModuleDestroy,
} from '@nestjs/common';
import { INTAKE_ACCOUNT, type IntakeAccount } from './intake.config.js';
import { IntakeService } from './intake.service.js';
import {
  MAILBOX_READER,
  MailboxMessageError,
  type MailboxReader,
} from './mailbox-reader.js';

// Chỉ hỏi database đã tới giờ chưa; mỗi phút đọc thư một lần do `inbound_mailboxes` giữ.
const TICK_MS = 15_000;

/** Chưa cấu hình hộp thư thì không chạy. Lỗi thì báo log và thử lại lượt sau. */
@Injectable()
export class IntakeWorker implements OnApplicationBootstrap, OnModuleDestroy {
  private readonly logger = new Logger(IntakeWorker.name);
  private readonly stopping = new AbortController();
  private loop?: Promise<void>;

  constructor(
    private readonly intake: IntakeService,
    @Inject(INTAKE_ACCOUNT) private readonly account: IntakeAccount | null,
    @Inject(MAILBOX_READER) private readonly reader: MailboxReader | null,
  ) {}

  onApplicationBootstrap(): void {
    if (this.account && this.reader) {
      this.loop = this.run(this.account.user, this.reader);
    }
  }

  async onModuleDestroy(): Promise<void> {
    this.stopping.abort();
    await this.loop;
  }

  private async run(mailbox: string, reader: MailboxReader): Promise<void> {
    const { signal } = this.stopping;
    while (!signal.aborted) {
      try {
        const result = await this.intake.poll(mailbox, reader, signal);
        if (result?.saved) {
          this.logger.log(`Hop thu kenh: ${result.saved} thu moi can xem tay`);
        }
      } catch (error) {
        if (!signal.aborted) {
          this.logger.error(`Khong doc duoc hop thu kenh: ${errorCode(error)}`);
        }
      }
      await sleep(TICK_MS, signal);
    }
  }
}

export function sleep(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    if (signal.aborted) return resolve();
    const done = () => {
      clearTimeout(timer);
      signal.removeEventListener('abort', done);
      resolve();
    };
    const timer = setTimeout(done, ms);
    signal.addEventListener('abort', done, { once: true });
  });
}

/** Không ghi error.message: trả lời của máy chủ thư có thể chứa địa chỉ. */
export function errorCode(error: unknown): string {
  if (!(error instanceof Error)) return 'khong ro';
  if (error instanceof MailboxMessageError) {
    return `${error.name} UID ${error.uid}`;
  }
  const { code, authenticationFailed } = error as Error & {
    code?: unknown;
    authenticationFailed?: unknown;
  };
  if (authenticationFailed === true) return 'sai tai khoan hoac mat khau';
  return typeof code === 'string' ? `${error.name} ${code}` : error.name;
}
