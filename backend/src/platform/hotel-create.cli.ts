import { NestFactory } from '@nestjs/core';
import { AppModule } from '../app.module.js';
import { HotelProvisionService } from './hotel-provision.service.js';
import { createHotelSchema } from './platform.schemas.js';

// npm run hotel:create <mã khách sạn> "<tên>"
const [code, name, ...extra] = process.argv.slice(2);
const input = createHotelSchema.safeParse({ code, name });

// Thừa tham số thường là quên ngoặc kép quanh tên: dừng, không lưu tên bị cắt.
if (!input.success || extra.length > 0) {
  console.error(
    [
      'Cach dung: npm run hotel:create <ma khach san> "<ten>"',
      '  Ma gom 2-16 chu cai khong dau hoac so, bat dau bang chu. Ten dat trong ngoac kep.',
    ].join('\n'),
  );
  process.exitCode = 1;
} else {
  const app = await NestFactory.createApplicationContext(AppModule, {
    logger: ['error', 'warn'],
  });
  try {
    const hotel = await app.get(HotelProvisionService).create(input.data);
    console.log(`Da tao khach san ${input.data.code} (id ${hotel.id}).`);
    console.log(
      `Chua co tai khoan nao. Tao chu: npm run staff:owner ${input.data.code} <ma nhan vien> "<ten>"`,
    );
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Loi khong ro');
    process.exitCode = 1;
  } finally {
    await app.close();
  }
}
