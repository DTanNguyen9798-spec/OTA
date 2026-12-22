import {
  BadRequestException,
  StandardSchemaValidationPipe,
} from '@nestjs/common';
import {
  assignAreaSchema,
  createAreaSchema,
  updateAreaSchema,
} from './area.schemas.js';

describe('createAreaSchema', () => {
  it('chuẩn hoá tên: NFC, bỏ khoảng trắng thừa; thứ tự mặc định 0', () => {
    expect(createAreaSchema.parse({ name: '  Quận   1 ' })).toEqual({
      name: 'Quận 1',
      sortOrder: 0,
    });
    // "ậ" tổ hợp (a + dấu mũ + dấu nặng) thành một ký tự.
    const decomposed = 'Quận 1';
    expect(createAreaSchema.parse({ name: decomposed }).name).toBe('Quận 1');
  });

  it.each([
    [{ name: '' }],
    [{ name: '   ' }],
    [{ name: 'x'.repeat(101) }],
    [{ name: 1 }],
    [{}],
    [{ name: 'Q1', sortOrder: -1 }],
    [{ name: 'Q1', sortOrder: 10_001 }],
    [{ name: 'Q1', sortOrder: 1.5 }],
    [{ name: 'Q1', sortOrder: '2' }],
    [{ name: 'Q1', id: '00000000-0000-4000-8000-000000000000' }],
  ])('từ chối %j', (body) => {
    expect(createAreaSchema.safeParse(body).success).toBe(false);
  });

  it('giá trị biên hợp lệ', () => {
    expect(
      createAreaSchema.parse({ name: 'x'.repeat(100), sortOrder: 10_000 }),
    ).toEqual({ name: 'x'.repeat(100), sortOrder: 10_000 });
  });
});

describe('updateAreaSchema', () => {
  it('sửa riêng tên hoặc riêng thứ tự', () => {
    expect(updateAreaSchema.parse({ name: ' Q3 ' })).toEqual({ name: 'Q3' });
    expect(updateAreaSchema.parse({ sortOrder: 5 })).toEqual({ sortOrder: 5 });
  });

  it.each([[{}], [{ name: ' ' }], [{ sortOrder: null }], [{ hotelId: 'x' }]])(
    'từ chối %j',
    (body) => {
      expect(updateAreaSchema.safeParse(body).success).toBe(false);
    },
  );
});

describe('toạ độ tâm khu vực', () => {
  it.each([
    [{ centerLat: -90, centerLng: -180 }],
    [{ centerLat: 90, centerLng: 180 }],
    [{ centerLat: null, centerLng: null }],
  ])('nhận %j', (center) => {
    expect(updateAreaSchema.parse(center)).toEqual(center);
    expect(createAreaSchema.parse({ name: 'Q1', ...center })).toMatchObject(
      center,
    );
  });

  it.each([
    [{ centerLat: 10 }],
    [{ centerLng: 106 }],
    [{ centerLat: 10, centerLng: null }],
    [{ centerLat: 90.1, centerLng: 0 }],
    [{ centerLat: 0, centerLng: -180.1 }],
    [{ centerLat: '10', centerLng: 106 }],
    [{ centerLat: Number.NaN, centerLng: 106 }],
  ])('từ chối %j', (center) => {
    expect(updateAreaSchema.safeParse(center).success).toBe(false);
    expect(createAreaSchema.safeParse({ name: 'Q1', ...center }).success).toBe(
      false,
    );
  });
});

// Cùng loại pipe toàn cục khai trong app.module.ts.
describe('thiếu một nửa toạ độ thì trả 400', () => {
  const pipe = new StandardSchemaValidationPipe();
  const catchError = async (schema: unknown, body: unknown) => {
    try {
      await pipe.transform(body, { type: 'body', schema } as never);
    } catch (error) {
      return error;
    }
    return undefined;
  };

  it.each([
    [{ centerLat: 10.7769 }],
    [{ centerLng: 106.7009 }],
    [{ centerLat: 10.7769, centerLng: null }],
    [{ centerLat: null, centerLng: 106.7009 }],
  ])('tạo và sửa với %j', async (center) => {
    for (const error of [
      await catchError(createAreaSchema, { name: 'Q1', ...center }),
      await catchError(updateAreaSchema, center),
    ]) {
      expect(error).toBeInstanceOf(BadRequestException);
      const response = (error as BadRequestException).getResponse();
      expect(response).toMatchObject({ statusCode: 400 });
      expect(JSON.stringify(response)).toContain(
        'Vĩ độ và kinh độ phải đi cùng nhau',
      );
    }
  });
});

describe('assignAreaSchema', () => {
  it('chuẩn hoá uuid về chữ thường', () => {
    expect(
      assignAreaSchema.parse({
        areaId: 'A0B1C2D3-0000-4000-8000-00000000000F',
      }),
    ).toEqual({ areaId: 'a0b1c2d3-0000-4000-8000-00000000000f' });
  });

  it.each([[{}], [{ areaId: null }], [{ areaId: 'q1' }]])(
    'từ chối %j',
    (body) => {
      expect(assignAreaSchema.safeParse(body).success).toBe(false);
    },
  );
});
