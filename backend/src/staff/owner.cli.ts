import { NestFactory } from '@nestjs/core';
import { AppModule } from '../app.module.js';
import { ownerSchema } from './staff.schemas.js';
import { StaffService } from './staff.service.js';

// npm run staff:owner <mã khách sạn> <mã nhân viên> "<tên hiển thị>" [id khách sạn]
const [hotelCode, staffCode, displayName, hotelId] = process.argv.slice(2);
const input = ownerSchema.safeParse({
  hotelCode,
  staffCode,
  displayName,
  hotelId,
});

if (!input.success) {
  console.error(
    'Cach dung: npm run staff:owner <ma khach san> <ma nhan vien> "<ten hien thi>" [id khach san, neu chua co ma]',
  );
  process.exitCode = 1;
} else {
  const app = await NestFactory.createApplicationContext(AppModule, {
    logger: ['error', 'warn'],
  });
  try {
    const result = await app.get(StaffService).provisionOwner(input.data);
    console.log(
      `${result.created ? 'Da tao' : 'Da dat lai mat khau'} chu khach san ${input.data.staffCode} (${input.data.hotelCode}).`,
    );
    console.log(
      `Mat khau tam, chi hien mot lan, phai doi khi dang nhap: ${result.temporaryPassword}`,
    );
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Loi khong ro');
    process.exitCode = 1;
  } finally {
    await app.close();
  }
}
