import { randomUUID } from 'node:crypto';
import {
  closeShiftSchema,
  recordExpenseSchema,
  shiftsQuerySchema,
} from './cash-shift.js';

const expense = (over: object) =>
  recordExpenseSchema.safeParse({
    requestId: randomUUID(),
    amountVnd: 20_000,
    reason: 'Mua nước',
    ...over,
  });

const closeBody = (over: object) =>
  closeShiftSchema.safeParse({
    requestId: randomUUID(),
    openingCashVnd: 500_000,
    countedCashVnd: 480_000,
    expected: {
      shiftId: randomUUID(),
      cashInVnd: 0,
      cashOutVnd: 0,
      expensesVnd: 0,
    },
    ...over,
  });

describe('recordExpenseSchema', () => {
  it('nhận số nguyên dương, cắt khoảng trắng của lý do', () => {
    const parsed = expense({ reason: '  Mua đá  ' });
    expect(parsed.success && parsed.data.reason).toBe('Mua đá');
  });

  it.each([
    ['số 0', { amountVnd: 0 }],
    ['số lẻ', { amountVnd: 10.5 }],
    ['quá trần', { amountVnd: 1_000_000_001 }],
    ['chuỗi số', { amountVnd: '1000' }],
    ['lý do trống', { reason: '   ' }],
    ['lý do quá dài', { reason: 'a'.repeat(201) }],
    ['lý do có xuống dòng', { reason: 'a\nb' }],
    ['thiếu mã yêu cầu', { requestId: undefined }],
    ['trường lạ', { shiftId: randomUUID() }],
  ])('chặn %s', (_, over) => {
    expect(expense(over).success).toBe(false);
  });

  it('thông báo lỗi không chép lại lý do đã gõ', () => {
    const parsed = expense({ reason: `Bí mật\n${'x'.repeat(10)}` });
    expect(JSON.stringify(parsed.error)).not.toContain('Bí mật');
  });
});

describe('closeShiftSchema', () => {
  it('nhận 0 đồng và két chưa mở', () => {
    expect(
      closeBody({
        openingCashVnd: 0,
        countedCashVnd: 0,
        expected: {
          shiftId: null,
          cashInVnd: 0,
          cashOutVnd: 0,
          expensesVnd: 0,
        },
      }).success,
    ).toBe(true);
  });

  it.each([
    ['tiền đầu ca âm', { openingCashVnd: -1 }],
    ['tiền đếm lẻ', { countedCashVnd: 1.5 }],
    ['tiền đếm quá trần', { countedCashVnd: 1_000_000_001 }],
    ['thiếu số đang thấy', { expected: undefined }],
    [
      'số đang thấy âm',
      {
        expected: {
          shiftId: null,
          cashInVnd: -1,
          cashOutVnd: 0,
          expensesVnd: 0,
        },
      },
    ],
  ])('chặn %s', (_, over) => {
    expect(closeBody(over).success).toBe(false);
  });
});

describe('shiftsQuerySchema', () => {
  it('mặc định 30, tối đa 100', () => {
    expect(shiftsQuerySchema.parse({}).limit).toBe(30);
    expect(shiftsQuerySchema.safeParse({ limit: '101' }).success).toBe(false);
    expect(shiftsQuerySchema.safeParse({ before: '1; drop' }).success).toBe(
      false,
    );
  });
});
