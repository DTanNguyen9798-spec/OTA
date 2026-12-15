import { Logger, Module } from '@nestjs/common';
import { FcmClient, PUSH_SENDER, type PushSender } from './fcm.client.js';
import { readFcmCredentials } from './push.config.js';
import { PushNotifier } from './push.notifier.js';

/**
 * Gửi thông báo đơn mới qua FCM. Chưa có khoá (`FCM_SERVICE_ACCOUNT_FILE`) thì tắt êm: máy chủ
 * vẫn chạy, quầy vẫn nhận đơn qua WebSocket. Chỉ NotificationModule nạp module này.
 */
@Module({
  providers: [
    {
      provide: PUSH_SENDER,
      useFactory: (): PushSender | null => {
        const { credentials, problem } = readFcmCredentials();
        const logger = new Logger('PushConfig');
        if (!credentials) {
          logger.log(problem ?? 'Tat bao don qua FCM');
          return null;
        }
        logger.log('Bao don qua FCM: bat');
        return new FcmClient(credentials);
      },
    },
    PushNotifier,
  ],
  exports: [PushNotifier],
})
export class PushModule {}
