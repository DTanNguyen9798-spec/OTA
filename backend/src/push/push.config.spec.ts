import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FCM_SERVICE_ACCOUNT_ENV, readFcmCredentials } from './push.config.js';

// Khoá giả, chỉ để kiểm tra không có gì lọt vào `problem`.
const SECRET = 'BI-MAT-KHONG-DUOC-IN';
const account = {
  type: 'service_account',
  project_id: 'du-an',
  client_email: 'bot@du-an.iam.gserviceaccount.com',
  private_key: `-----BEGIN PRIVATE KEY-----\n${SECRET}\n-----END PRIVATE KEY-----\n`,
};
const env = { [FCM_SERVICE_ACCOUNT_ENV]: ' /khoa/bi-mat.json ' };

describe('readFcmCredentials', () => {
  it('chua dat bien moi truong thi tat FCM va khong doc file', () => {
    const read = vi.fn();
    for (const empty of [{}, { [FCM_SERVICE_ACCOUNT_ENV]: '   ' }]) {
      const result = readFcmCredentials(empty, read);
      expect(result.credentials).toBeNull();
      expect(result.problem).toContain('chua dat');
    }
    expect(read).not.toHaveBeenCalled();
  });

  it('file hop le: bo khoang trang cua duong dan va tra du ba truong', () => {
    const read = vi.fn(() => JSON.stringify(account));
    expect(readFcmCredentials(env, read)).toEqual({
      credentials: {
        projectId: account.project_id,
        clientEmail: account.client_email,
        privateKey: account.private_key,
      },
    });
    expect(read).toHaveBeenCalledWith('/khoa/bi-mat.json');
  });

  it('khong doc duoc file: khong nem loi, khong lo duong dan', () => {
    const result = readFcmCredentials(env, () => {
      throw new Error(`ENOENT /khoa/bi-mat.json ${SECRET}`);
    });
    expect(result.credentials).toBeNull();
    expect(result.problem).toContain('khong doc duoc');
    expect(result.problem).not.toContain('bi-mat');
    expect(result.problem).not.toContain(SECRET);
  });

  it.each([
    ['khong phai JSON', `{ ${SECRET}`],
    ['JSON khong phai object', 'null'],
    ['sai loai', JSON.stringify({ ...account, type: 'authorized_user' })],
    ['thieu project_id', JSON.stringify({ ...account, project_id: '' })],
    ['email sai', JSON.stringify({ ...account, client_email: SECRET })],
    ['khong co khoa rieng', JSON.stringify({ ...account, private_key: SECRET })],
  ])('file %s thi tat FCM, khong lo noi dung', (_, text) => {
    const result = readFcmCredentials(env, () => text);
    expect(result.credentials).toBeNull();
    expect(result.problem).toContain('khong phai khoa');
    expect(result.problem).not.toContain(SECRET);
    expect(result.problem).not.toContain('bi-mat');
  });

  it('mac dinh doc file that tren dia', () => {
    const dir = mkdtempSync(join(tmpdir(), 'fcm-'));
    try {
      const path = join(dir, 'account.json');
      writeFileSync(path, JSON.stringify(account));
      const result = readFcmCredentials({ [FCM_SERVICE_ACCOUNT_ENV]: path });
      expect(result.credentials?.projectId).toBe('du-an');
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
