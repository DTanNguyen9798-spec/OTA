import {
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import pg from 'pg';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { lockActor } from '../staff/lock-actor.js';
import { AreaService } from './area.service.js';

vi.mock('../platform/lock-platform-actor.js', () => ({
  lockPlatformActor: vi.fn(),
}));

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) =>
      Promise.resolve({ ...user, role: 'owner' }),
    );
});

const admin = { id: 'adm-1' } as never;
const staff = { id: 'st-1', hotelId: 'h-1' } as never;

function setup() {
  const dbQuery = vi.fn();
  const txQuery = vi.fn();
  const tx = { query: txQuery };
  const db = {
    query: dbQuery,
    transaction: vi.fn((work: (t: typeof tx) => Promise<unknown>) => work(tx)),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const platformAudit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new AreaService(
    db as never,
    audit as never,
    platformAudit as never,
  );
  return { service, db, dbQuery, txQuery, tx, audit, platformAudit };
}

const q = (rows: unknown[]) => ({ rows });

describe('AreaService', () => {
  it('list: tra ve cac khu vuc tu db', async () => {
    const { service, dbQuery } = setup();
    const rows = [{ id: '1', name: 'Q1', sortOrder: 0 }];
    dbQuery.mockResolvedValueOnce(rows);
    await expect(service.list()).resolves.toBe(rows);
    expect(dbQuery.mock.calls[0][0]).toContain('FROM areas');
  });

  describe('create', () => {
    it('them khu vuc va ghi nhat ky he thong', async () => {
      const { service, txQuery, platformAudit, tx } = setup();
      const area = { id: 'a-1', name: 'Quan 1', sortOrder: 3 };
      txQuery.mockResolvedValueOnce(q([area]));
      await expect(
        service.create(admin, { name: 'Quan 1', sortOrder: 3 }),
      ).resolves.toEqual(area);
      expect(txQuery.mock.calls[0][1]).toEqual(['Quan 1', 3, null, null]);
      expect(platformAudit.record).toHaveBeenCalledWith(tx, {
        actorId: 'adm-1',
        action: 'area.created',
        target: { type: 'area', id: 'a-1' },
        details: {
          name: 'Quan 1',
          sortOrder: 3,
          centerLat: undefined,
          centerLng: undefined,
        },
      });
    });

    it('co toa do: ghi dung thu tu lat, lng va ghi nhat ky', async () => {
      const { service, txQuery, platformAudit } = setup();
      const input = {
        name: 'Quan 1',
        sortOrder: 3,
        centerLat: 10.7769,
        centerLng: 106.7009,
      };
      const area = { id: 'a-1', ...input };
      txQuery.mockResolvedValueOnce(q([area]));
      await expect(service.create(admin, input)).resolves.toEqual(area);
      expect(txQuery.mock.calls[0][0]).toContain(
        '(name, sort_order, center_lat, center_lng)',
      );
      expect(txQuery.mock.calls[0][1]).toEqual([
        'Quan 1',
        3,
        10.7769,
        106.7009,
      ]);
      expect(platformAudit.record.mock.calls[0][1]).toMatchObject({
        action: 'area.created',
        details: { centerLat: 10.7769, centerLng: 106.7009 },
      });
    });

    it('toa do 0,0 la gia tri that, khong bi doi thanh null', async () => {
      const { service, txQuery } = setup();
      const input = { name: 'X', sortOrder: 0, centerLat: 0, centerLng: 0 };
      txQuery.mockResolvedValueOnce(q([{ id: 'a-1', ...input }]));
      await service.create(admin, input);
      expect(txQuery.mock.calls[0][1]).toEqual(['X', 0, 0, 0]);
    });

    it('trung ten (areas_name_key) thi nem 409 area_name_taken', async () => {
      const { service, txQuery } = setup();
      const err = new pg.DatabaseError('dup', 0, 'error');
      err.constraint = 'areas_name_key';
      txQuery.mockRejectedValueOnce(err);
      const promise = service.create(admin, { name: 'Quan 1', sortOrder: 0 });
      await expect(promise).rejects.toBeInstanceOf(ConflictException);
      await expect(promise).rejects.toMatchObject({
        response: { errorCode: 'area_name_taken' },
      });
    });

    it('loi khac thi nem lai nguyen ven', async () => {
      const { service, txQuery } = setup();
      const err = new Error('mat ket noi');
      txQuery.mockRejectedValueOnce(err);
      await expect(
        service.create(admin, { name: 'X', sortOrder: 0 }),
      ).rejects.toBe(err);
    });
  });

  describe('update', () => {
    const before = { id: 'a-1', name: 'Cu', sortOrder: 1 };

    it('khong tim thay thi nem NotFound va khong ghi nhat ky', async () => {
      const { service, txQuery, platformAudit } = setup();
      txQuery.mockResolvedValueOnce(q([]));
      await expect(service.update(admin, 'a-1', {})).rejects.toBeInstanceOf(
        NotFoundException,
      );
      expect(platformAudit.record).not.toHaveBeenCalled();
    });

    it('ghi nhat ky voi gia tri cu va moi chi cho truong doi', async () => {
      const { service, txQuery, platformAudit, tx } = setup();
      const after = { ...before, name: 'Moi' };
      txQuery
        .mockResolvedValueOnce(q([before]))
        .mockResolvedValueOnce(q([after]));
      await expect(
        service.update(admin, 'a-1', { name: 'Moi' }),
      ).resolves.toEqual(after);
      expect(txQuery.mock.calls[1][1]).toEqual([
        'a-1',
        'Moi',
        null,
        false,
        null,
        null,
      ]);
      expect(platformAudit.record).toHaveBeenCalledWith(tx, {
        actorId: 'adm-1',
        action: 'area.updated',
        target: { type: 'area', id: 'a-1' },
        details: { nameFrom: 'Cu', nameTo: 'Moi' },
      });
    });

    it('khong co gia tri nao doi thi khong ghi nhat ky', async () => {
      const { service, txQuery, platformAudit } = setup();
      txQuery
        .mockResolvedValueOnce(q([before]))
        .mockResolvedValueOnce(q([before]));
      await service.update(admin, 'a-1', { sortOrder: 1 });
      expect(platformAudit.record).not.toHaveBeenCalled();
    });

    it('sua toa do: ghi gia tri moi, nhat ky co toa do cu va moi', async () => {
      const { service, txQuery, platformAudit, tx } = setup();
      const center = { centerLat: 10.7769, centerLng: 106.7009 };
      const old = { ...before, centerLat: 10.5, centerLng: 106.5 };
      const after = { ...before, ...center };
      txQuery.mockResolvedValueOnce(q([old])).mockResolvedValueOnce(q([after]));
      await expect(service.update(admin, 'a-1', center)).resolves.toEqual(
        after,
      );
      expect(txQuery.mock.calls[1][1]).toEqual([
        'a-1',
        null,
        null,
        true,
        10.7769,
        106.7009,
      ]);
      expect(platformAudit.record).toHaveBeenCalledWith(tx, {
        actorId: 'adm-1',
        action: 'area.updated',
        target: { type: 'area', id: 'a-1' },
        details: {
          centerLatFrom: 10.5,
          centerLatTo: 10.7769,
          centerLngFrom: 106.5,
          centerLngTo: 106.7009,
        },
      });
    });

    it('xoa toa do: ghi null va ghi nhat ky gia tri cu', async () => {
      const { service, txQuery, platformAudit } = setup();
      const old = { ...before, centerLat: 10.5, centerLng: 106.5 };
      const after = { ...before, centerLat: null, centerLng: null };
      txQuery.mockResolvedValueOnce(q([old])).mockResolvedValueOnce(q([after]));
      await service.update(admin, 'a-1', { centerLat: null, centerLng: null });
      expect(txQuery.mock.calls[1][1]).toEqual([
        'a-1',
        null,
        null,
        true,
        null,
        null,
      ]);
      expect(platformAudit.record.mock.calls[0][1]).toMatchObject({
        details: {
          centerLatFrom: 10.5,
          centerLatTo: null,
          centerLngFrom: 106.5,
          centerLngTo: null,
        },
      });
    });

    it('doi sang ten da co thi nem 409', async () => {
      const { service, txQuery } = setup();
      const err = new pg.DatabaseError('dup', 0, 'error');
      err.constraint = 'areas_name_key';
      txQuery.mockResolvedValueOnce(q([before])).mockRejectedValueOnce(err);
      await expect(
        service.update(admin, 'a-1', { name: 'Trung' }),
      ).rejects.toBeInstanceOf(ConflictException);
    });
  });

  describe('remove', () => {
    const area = { id: 'a-1', name: 'Quan 1', sortOrder: 2 };

    it('khong tim thay thi nem NotFound, khong xoa', async () => {
      const { service, txQuery, platformAudit } = setup();
      txQuery.mockResolvedValueOnce(q([]));
      await expect(service.remove(admin, 'a-1')).rejects.toBeInstanceOf(
        NotFoundException,
      );
      expect(txQuery).toHaveBeenCalledTimes(1);
      expect(txQuery.mock.calls[0][0]).toContain('FOR UPDATE');
      expect(platformAudit.record).not.toHaveBeenCalled();
    });

    it('con khach san gan thi nem 409 area_in_use, khong xoa', async () => {
      const { service, txQuery, platformAudit } = setup();
      txQuery
        .mockResolvedValueOnce(q([area]))
        .mockResolvedValueOnce(q([{ count: 2 }]));
      const promise = service.remove(admin, 'a-1');
      await expect(promise).rejects.toBeInstanceOf(ConflictException);
      await expect(promise).rejects.toMatchObject({
        response: {
          errorCode: 'area_in_use',
          message: expect.stringContaining('2 khách sạn'),
        },
      });
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(platformAudit.record).not.toHaveBeenCalled();
    });

    it('khoa ngoai chan (23503) thi cung nem 409 area_in_use', async () => {
      const { service, txQuery, platformAudit } = setup();
      const err = new pg.DatabaseError('fk', 0, 'error');
      err.code = '23503';
      txQuery
        .mockResolvedValueOnce(q([area]))
        .mockResolvedValueOnce(q([{ count: 0 }]))
        .mockRejectedValueOnce(err);
      await expect(service.remove(admin, 'a-1')).rejects.toMatchObject({
        response: { errorCode: 'area_in_use' },
      });
      expect(platformAudit.record).not.toHaveBeenCalled();
    });

    it('chua gan khach san: xoa va ghi nhat ky he thong', async () => {
      const { service, txQuery, platformAudit, tx } = setup();
      txQuery
        .mockResolvedValueOnce(q([area]))
        .mockResolvedValueOnce(q([{ count: 0 }]))
        .mockResolvedValueOnce(q([]));
      await expect(service.remove(admin, 'a-1')).resolves.toEqual(area);
      expect(txQuery.mock.calls[2]).toEqual([
        'DELETE FROM areas WHERE id = $1',
        ['a-1'],
      ]);
      expect(platformAudit.record).toHaveBeenCalledWith(tx, {
        actorId: 'adm-1',
        action: 'area.deleted',
        target: { type: 'area', id: 'a-1' },
        details: { name: 'Quan 1', sortOrder: 2 },
      });
    });

    it('khu vuc co toa do: xoa va tra ve kem toa do', async () => {
      const { service, txQuery } = setup();
      const located = { ...area, centerLat: 10.7769, centerLng: 106.7009 };
      txQuery
        .mockResolvedValueOnce(q([located]))
        .mockResolvedValueOnce(q([{ count: 0 }]))
        .mockResolvedValueOnce(q([]));
      await expect(service.remove(admin, 'a-1')).resolves.toEqual(located);
      expect(txQuery.mock.calls[2][1]).toEqual(['a-1']);
    });
  });

  describe('hotelArea', () => {
    it('tra ve khu vuc cua khach san dang dang nhap', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValueOnce([{ areaId: 'a-1', areaName: 'Quan 1' }]);
      await expect(service.hotelArea(staff)).resolves.toEqual({
        areaId: 'a-1',
        areaName: 'Quan 1',
      });
      expect(dbQuery.mock.calls[0][1]).toEqual(['h-1']);
    });

    it('khong thay khach san thi nem NotFound', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValueOnce([]);
      await expect(service.hotelArea(staff)).rejects.toBeInstanceOf(
        NotFoundException,
      );
    });
  });

  describe('setHotelArea', () => {
    it('vua bi ha vai tro thi 403, phien vua bi thu hoi thi 401: khong doc, khong ghi', async () => {
      const { service, txQuery, audit } = setup();
      vi.mocked(lockActor).mockImplementationOnce((_tx, user) =>
        Promise.resolve({ ...user, role: 'receptionist' }),
      );
      await expect(service.setHotelArea(staff, null)).rejects.toBeInstanceOf(
        ForbiddenException,
      );
      vi.mocked(lockActor).mockRejectedValueOnce(new UnauthorizedException());
      await expect(service.setHotelArea(staff, null)).rejects.toBeInstanceOf(
        UnauthorizedException,
      );
      expect(txQuery).not.toHaveBeenCalled();
      expect(audit.record).not.toHaveBeenCalled();
    });

    it('khong thay khach san thi nem NotFound', async () => {
      const { service, txQuery } = setup();
      txQuery.mockResolvedValueOnce(q([]));
      await expect(service.setHotelArea(staff, null)).rejects.toBeInstanceOf(
        NotFoundException,
      );
    });

    it('khu vuc khong ton tai thi nem NotFound, khong cap nhat', async () => {
      const { service, txQuery, audit } = setup();
      txQuery
        .mockResolvedValueOnce(q([{ areaId: null }]))
        .mockResolvedValueOnce(q([]));
      await expect(service.setHotelArea(staff, 'a-x')).rejects.toBeInstanceOf(
        NotFoundException,
      );
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(audit.record).not.toHaveBeenCalled();
    });

    it('gan khu vuc moi: cap nhat va ghi nhat ky assigned', async () => {
      const { service, txQuery, audit, tx } = setup();
      txQuery
        .mockResolvedValueOnce(q([{ areaId: null }]))
        .mockResolvedValueOnce(q([{ name: 'Quan 1' }]))
        .mockResolvedValueOnce(q([]));
      await expect(service.setHotelArea(staff, 'a-1')).resolves.toEqual({
        areaId: 'a-1',
        areaName: 'Quan 1',
      });
      expect(txQuery.mock.calls[2][1]).toEqual(['h-1', 'a-1']);
      expect(audit.record).toHaveBeenCalledWith(tx, {
        hotelId: 'h-1',
        actorId: 'st-1',
        action: 'hotel.area_assigned',
        target: { type: 'hotel', id: 'h-1' },
        details: { areaIdFrom: null, areaIdTo: 'a-1' },
      });
    });

    it('go khu vuc: khong tra cuu khu vuc, ghi nhat ky unassigned', async () => {
      const { service, txQuery, audit } = setup();
      txQuery
        .mockResolvedValueOnce(q([{ areaId: 'a-1' }]))
        .mockResolvedValueOnce(q([]));
      await expect(service.setHotelArea(staff, null)).resolves.toEqual({
        areaId: null,
        areaName: null,
      });
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(audit.record.mock.calls[0][1]).toMatchObject({
        action: 'hotel.area_unassigned',
        details: { areaIdFrom: 'a-1', areaIdTo: null },
      });
    });

    it('gan lai cung khu vuc thi khong cap nhat, khong ghi nhat ky', async () => {
      const { service, txQuery, audit } = setup();
      txQuery
        .mockResolvedValueOnce(q([{ areaId: 'a-1' }]))
        .mockResolvedValueOnce(q([{ name: 'Quan 1' }]));
      await expect(service.setHotelArea(staff, 'a-1')).resolves.toEqual({
        areaId: 'a-1',
        areaName: 'Quan 1',
      });
      expect(txQuery).toHaveBeenCalledTimes(2);
      expect(audit.record).not.toHaveBeenCalled();
    });
  });
});
