import { UnauthorizedException } from '@nestjs/common';
import type pg from 'pg';
import { lockPlatformActor } from './lock-platform-actor.js';
import type { PlatformAdmin } from './platform.types.js';

const actor = { id: 'adm-1', sessionId: 'ps-1' } as PlatformAdmin;

function setup(found: unknown[]) {
  const query = vi
    .fn()
    .mockResolvedValueOnce({ rows: [{}] })
    .mockResolvedValueOnce({ rows: found });
  return { query, tx: { query } as unknown as pg.ClientBase };
}

describe('lockPlatformActor', () => {
  it('khoá dòng người bằng câu riêng rồi mới đọc lại phiên', async () => {
    const { query, tx } = setup([{}]);
    await lockPlatformActor(tx, actor);
    const [lock, read] = query.mock.calls as [string, unknown[]][];
    expect(lock[0]).toMatch(/FROM platform_admins .*FOR SHARE/);
    expect(lock[1]).toEqual(['adm-1']);
    expect(read[0]).toContain('platform_admin_sessions');
    expect(read[0]).not.toContain('FOR ');
    expect(read[1]).toEqual(['adm-1', 'ps-1']);
  });

  it('phiên không còn dùng được thì 401', async () => {
    await expect(lockPlatformActor(setup([]).tx, actor)).rejects.toBeInstanceOf(
      UnauthorizedException,
    );
  });
});
