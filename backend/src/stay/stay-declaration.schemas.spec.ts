import { pendingDeclarationSchema } from './stay-declaration.schemas.js';

describe('pendingDeclarationSchema', () => {
  it('khong gui gi thi hop le, scope de trong (mac dinh current do noi dung xu ly)', () => {
    const r = pendingDeclarationSchema.safeParse({});
    expect(r.success).toBe(true);
    expect(r.data).toEqual({});
    expect(r.data?.scope).toBeUndefined();
  });

  it('scope current va past hop le', () => {
    for (const scope of ['current', 'past'] as const) {
      expect(pendingDeclarationSchema.parse({ scope })).toEqual({ scope });
    }
  });

  it('scope khac bi tu choi', () => {
    for (const scope of ['future', '', 'CURRENT', ' past']) {
      expect(pendingDeclarationSchema.safeParse({ scope }).success).toBe(false);
    }
  });

  it('thuoc tinh thua bi tu choi (strict)', () => {
    expect(pendingDeclarationSchema.safeParse({ extra: 1 }).success).toBe(
      false,
    );
    expect(
      pendingDeclarationSchema.safeParse({ scope: 'past', extra: 1 }).success,
    ).toBe(false);
  });

  it('kieu sai bi tu choi', () => {
    for (const body of [
      { scope: 1 },
      { scope: null },
      { scope: ['current'] },
      { scope: {} },
      null,
      'current',
      42,
    ]) {
      expect(pendingDeclarationSchema.safeParse(body).success).toBe(false);
    }
  });
});
