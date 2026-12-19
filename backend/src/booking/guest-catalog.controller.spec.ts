import { describe, expect, it, vi } from 'vitest';
import { DEFAULT_BOOKING_RULES } from '../hotel/booking-rules.js';
import { GuestCatalogController } from './guest-catalog.controller.js';
import type { GuestCatalogService } from './guest-catalog.service.js';

describe('GuestCatalogController.rules', () => {
  const controller = new GuestCatalogController({
    areas: vi.fn(),
  } as unknown as GuestCatalogService);

  it('trả mức quy tắc mặc định', () => {
    expect(controller.rules()).toEqual(DEFAULT_BOOKING_RULES);
  });

  it('trả bản sao, không lộ đối tượng gốc', () => {
    expect(controller.rules()).not.toBe(DEFAULT_BOOKING_RULES);
  });
});
