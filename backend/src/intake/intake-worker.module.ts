import { Logger, Module } from '@nestjs/common';
import { ImapMailboxReader } from './imap-mailbox.reader.js';
import {
  INTAKE_ACCOUNT,
  type IntakeAccount,
  readIntakeAccount,
} from './intake.config.js';
import { IntakeService } from './intake.service.js';
import { IntakeWorker } from './intake.worker.js';
import { MAILBOX_READER, type MailboxReader } from './mailbox-reader.js';
import { RawEmailPurgeWorker } from './raw-email-purge.worker.js';

/** Nạp module này là bắt đầu đọc hộp thư (nếu đã cấu hình) và xoá thư gốc quá hạn. Chỉ ServerModule được nạp. */
@Module({
  providers: [
    IntakeService,
    IntakeWorker,
    RawEmailPurgeWorker,
    {
      provide: INTAKE_ACCOUNT,
      useFactory: (): IntakeAccount | null => {
        const { account, problem } = readIntakeAccount();
        if (problem) new Logger('IntakeConfig').warn(problem);
        return account;
      },
    },
    {
      provide: MAILBOX_READER,
      inject: [INTAKE_ACCOUNT],
      useFactory: (account: IntakeAccount | null): MailboxReader | null =>
        account && new ImapMailboxReader(account),
    },
  ],
})
export class IntakeWorkerModule {}
