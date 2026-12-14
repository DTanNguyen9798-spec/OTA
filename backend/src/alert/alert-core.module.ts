import { Logger, Module } from '@nestjs/common';
import { CryptoModule } from '../crypto/crypto.module.js';
import { ALERT_PROVIDER, type AlertProvider } from './alert-provider.js';
import {
  ALERT_CONFIG,
  type AlertConfig,
  readAlertConfig,
} from './alert.config.js';
import { FakeAlertProvider } from './fake-alert.provider.js';

/** Cấu hình và nhà cung cấp tin nhắn, dùng chung cho API số nhận tin và worker báo lại. */
@Module({
  imports: [CryptoModule],
  providers: [
    {
      provide: ALERT_CONFIG,
      useFactory: (): AlertConfig => {
        const { config, problems } = readAlertConfig();
        const logger = new Logger('AlertConfig');
        for (const problem of problems) logger.warn(problem);
        return config;
      },
    },
    {
      provide: ALERT_PROVIDER,
      inject: [ALERT_CONFIG],
      // Chưa có nhà cung cấp thật (PR 5 chờ chủ dự án chọn).
      useFactory: (config: AlertConfig): AlertProvider | null =>
        config.provider === 'fake' ? new FakeAlertProvider() : null,
    },
  ],
  exports: [ALERT_CONFIG, ALERT_PROVIDER, CryptoModule],
})
export class AlertCoreModule {}
