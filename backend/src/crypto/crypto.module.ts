import { Logger, Module } from '@nestjs/common';
import { FieldCrypto } from './field-crypto.js';

@Module({
  providers: [
    {
      provide: FieldCrypto,
      useFactory: () => {
        const crypto = FieldCrypto.fromEnv();
        if (crypto.problem) {
          // Chỉ tắt các tính năng cần mã hoá (số nhận tin), không chặn máy chủ khởi động.
          new Logger('FieldCrypto').warn(
            `Tat ma hoa cap truong: ${crypto.problem}`,
          );
        }
        return crypto;
      },
    },
  ],
  exports: [FieldCrypto],
})
export class CryptoModule {}
