import { defineConfig } from 'vitest/config';

export default defineConfig({
  resolve: { tsconfigPaths: true },
  test: {
    globals: true,
    root: './',
    include: ['**/*.e2e-spec.ts'],
    // afterAll đóng app rồi DROP DATABASE (chờ kết nối đóng hết); chạy cả bộ song song thì
    // có lúc quá 10 giây mặc định.
    hookTimeout: 60_000,
    // Máy nặng hoặc CI chậm thì test gọi database dễ quá 5 giây mặc định.
    testTimeout: 30_000,
    maxWorkers: 4,
    // Test nạp `.env` nhưng không ghi đè biến đã có: để trống thì không bao giờ đọc hộp thư thật.
    env: { INTAKE_IMAP_USER: '', INTAKE_IMAP_PASSWORD: '' },
  },
});
