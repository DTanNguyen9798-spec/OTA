import { Logger } from '@nestjs/common';
import type {
  AlertMessage,
  AlertProvider,
  SendResult,
} from './alert-provider.js';

const KEEP = 100;

/**
 * Nhà cung cấp giả cho dev và test: không gọi ra ngoài, chỉ giữ tin trong bộ nhớ.
 * Log không ghi số người nhận.
 */
export class FakeAlertProvider implements AlertProvider {
  readonly name = 'fake';
  readonly deduplicates = false;
  /** Tin đã nhận, mới nhất ở cuối, tối đa 100 tin. */
  readonly sent: AlertMessage[] = [];
  private readonly logger = new Logger(FakeAlertProvider.name);

  /** Test đổi hàm này để giả lập từ chối, treo, ném lỗi. */
  respond: (message: AlertMessage, signal: AbortSignal) => Promise<SendResult> =
    (message) =>
      Promise.resolve({
        outcome: 'accepted',
        providerMessageId: `fake-${message.messageId}`,
        costVnd: 0,
      });

  send(message: AlertMessage, signal: AbortSignal): Promise<SendResult> {
    // Đã huỷ thì không gửi, như nhà cung cấp thật phải làm.
    if (signal.aborted) {
      return Promise.resolve({
        outcome: 'rejected',
        code: 'aborted',
        retryable: true,
      });
    }
    this.sent.push(message);
    if (this.sent.length > KEEP) this.sent.shift();
    // Chỉ ghi ID tin: không số, không nội dung.
    this.logger.log(`Tin gia #${message.messageId}`);
    return this.respond(message, signal);
  }
}
