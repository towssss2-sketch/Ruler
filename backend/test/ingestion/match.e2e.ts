import { randomUUID } from 'node:crypto';
import { app, baseUrl, login, register, repository, request } from '../auth/fixture';
import { installDocumentFixture } from '../document/fixture';
import { docxFixture } from './file-fixture';
import { startPreviewProcess, stopPreviewProcess, processRequest } from './preview-process-fixture';
import { PreviewAttemptService } from '../../src/modules/ingestion/extraction/preview-attempt.service';
import * as rules from '../../src/modules/ingestion/extraction/document-rules';

installDocumentFixture();
afterEach((): void => { jest.restoreAllMocks(); });
type Fixture = Awaited<ReturnType<typeof docxFixture>>;
const number = '(2026)虚构民初123号';
const path = (id: string, attempt: string): string => `/ingestion/${id}/preview-attempts/${attempt}/match`;
const read = (f: Fixture, attempt: string): ReturnType<typeof request> => request(path(f.id, attempt), undefined, f.access);
async function preview(f: Fixture): Promise<string> {
  const result = await request(`/ingestion/${f.id}/preview`, {}, f.access);
  expect(result.status).toBe(201);
  return result.data.attemptId as string;
}
async function add(ownerId: string, court = '虚构甲法院', caseNo = number): Promise<string> {
  const record = await repository.db.case.create({ data: { ownerId, caseNo, court, cause: '虚构测试案由',
    members: { create: { userId: ownerId, invitedBy: ownerId, role: 'OWNER', status: 'ACCEPTED', acceptedAt: new Date() } } } });
  return record.id;
}

describe('提取案号匹配记录', (): void => {
  it('真实 DOCX 全角去重、仅本人精确命中，独立后端重启和重登后仍可复核且不归档', async (): Promise<void> => {
    const f = await docxFixture(`法律服务合同\n（2026）虚构民初123号\n${number}\n虚构私密段落`);
    await add((await register()).id, '虚构其他用户法院');
    await add(f.userId, '虚构近似法院', '(2026)虚构民初1234号');
    const removed = await add(f.userId, '虚构已删除法院');
    await repository.db.case.update({ where: { id: removed }, data: { deletedAt: new Date() } });
    const id = await add(f.userId);
    const original = await repository.db.ingestionRecord.findUniqueOrThrow({ where: { id: f.id } });
    const first = await startPreviewProcess(false);
    let attemptId: string;
    try {
      const result = await processRequest(first, `/ingestion/${f.id}/preview`, f.access, {});
      expect(result.status).toBe(201); attemptId = result.data.attemptId as string;
    } finally { await stopPreviewProcess(first); }
    const expected = { attemptId, state: 'RECORDED', match: { ruleVersion: 'case-no-v1', result: 'SINGLE',
      candidates: [{ id, caseNo: number, court: '虚构甲法院' }], requiresConfirmation: true } };
    const second = await startPreviewProcess(false);
    try {
      expect(first.child.pid).not.toBe(second.child.pid);
      const token = (await login({ id: f.userId, email: f.email })).accessToken;
      expect((await processRequest(second, path(f.id, attemptId), token)).data).toEqual(expected);
    } finally { await stopPreviewProcess(second); }
    const spy = jest.spyOn(rules, 'suggestDocument');
    expect((await read(f, attemptId)).data).toEqual(expected); expect(spy).not.toHaveBeenCalled();
    const response = await fetch(baseUrl + path(f.id, attemptId), { headers: { authorization: 'Bearer ' + f.access } });
    expect(response.headers.get('cache-control')).toBe('private, no-store'); await response.arrayBuffer();
    const attempts = await repository.db.ingestionPreviewAttempt.findMany({ where: { ingestionId: f.id } });
    expect(attempts).toHaveLength(1);
    const bytes = Buffer.from(attempts[0]!.matchSnapshot!);
    expect(bytes.subarray(0, 4).toString()).toBe('GCM1');
    const audit = await repository.db.auditLog.findMany({ where: { resourceId: f.id } });
    for (const privateValue of [number, id, '虚构甲法院', '虚构私密段落']) {
      expect(bytes.includes(Buffer.from(privateValue))).toBe(false);
      expect(JSON.stringify(audit).includes(privateValue)).toBe(false);
    }
    expect(await repository.db.ingestionRecord.findUniqueOrThrow({ where: { id: f.id } })).toEqual(original);
    expect(await repository.db.document.count({ where: { ingestionId: f.id } })).toBe(0);
  });

  it('未命中后新增、同号多院、改法院、改号、删除或同数替换均重新核对，不泄露旧候选', async (): Promise<void> => {
    const f = await docxFixture(number), empty = await preview(f);
    expect((await read(f, empty)).data.match).toMatchObject({ result: 'NO_MATCH', candidates: [] });
    const first = await add(f.userId), single = await preview(f);
    const changed = async (attemptId: string): Promise<void> => {
      expect((await read(f, attemptId)).data).toEqual({ attemptId, state: 'CHANGED', match: null });
    };
    await changed(empty);
    const second = await add(f.userId, '虚构乙法院'); await changed(single);
    const multiple = await preview(f);
    expect((await read(f, multiple)).data.match).toMatchObject({ result: 'MULTIPLE', candidates: [{}, {}] });
    await repository.db.case.update({ where: { id: first }, data: { court: '虚构丙法院' } });
    await changed(multiple);
    const edited = await preview(f);
    await repository.db.case.update({ where: { id: first }, data: { caseNo: '(2026)虚构民初5号' } });
    await changed(edited);
    const beforeDelete = await preview(f);
    await repository.db.case.update({ where: { id: second }, data: { deletedAt: new Date() } });
    await changed(beforeDelete);
    await add(f.userId, '虚构乙法院'); await changed(beforeDelete);
    expect((await read(f, empty)).data.state).toBe('CHANGED');
  });

  it('无案号、10与11案号、20与21案件边界不把截断候选误判为唯一', async (): Promise<void> => {
    const f = await docxFixture('无案号虚构文本'), attempts = app.get(PreviewAttemptService);
    const check = async (text: string, result: string, count: number): Promise<void> => {
      const { attemptId } = await attempts.begin(f.userId, f.id);
      await attempts.finish(f.userId, f.id, attemptId, { state: 'TEXT', text });
      const data = (await read(f, attemptId)).data;
      expect(data.match).toMatchObject({ result, requiresConfirmation: true });
      expect((data.match as { candidates: unknown[] }).candidates).toHaveLength(count);
    };
    await check('无案号', 'NO_NUMBER', 0);
    const numbers = [number, ...Array.from({ length: 9 }, (_, i) => `(2026)虚构民初${i}号`)].join('\n');
    await add(f.userId); await check(numbers, 'SINGLE', 1);
    await check(numbers + '\n(2026)虚构民初11号', 'NUMBER_LIMIT', 0);
    for (let i = 1; i < 20; i++) await add(f.userId, `虚构${i}法院`);
    await check(number, 'MULTIPLE', 20);
    await add(f.userId, '虚构超限法院'); await check(number, 'CASE_LIMIT', 0);
  });

  it('登录、用户、附件、尝试、删除与参数边界，不允许传入查询范围', async (): Promise<void> => {
    const f = await docxFixture(number), other = await docxFixture(number), id = await preview(f);
    expect((await request(path(f.id, id))).status).toBe(401);
    expect((await request(path(f.id, id), undefined, other.access)).status).toBe(403);
    expect((await read(other, id)).status).toBe(403);
    expect((await read(f, randomUUID())).status).toBe(403);
    expect((await read(f, 'bad')).status).toBe(400);
    for (const query of ['?userId=a', '?caseNo=a', '?__proto__=x', '?caseId=a&caseId=b']) {
      expect((await request(path(f.id, id) + query, undefined, f.access)).status).toBe(400);
    }
    await repository.db.user.update({ where: { id: f.userId }, data: { deletedAt: new Date() } });
    await expect(app.get(PreviewAttemptService).match(f.userId, f.id, id)).rejects.toMatchObject({ status: 403 });
    await repository.db.user.update({ where: { id: f.userId }, data: { deletedAt: null } });
    await repository.db.ingestionRecord.update({ where: { id: f.id }, data: { deletedAt: new Date() } });
    expect((await read(f, id)).status).toBe(403);
  });

  it('旧分类不回填匹配，运行中、失败与中断无结果，密文复制到其他尝试不能解密', async (): Promise<void> => {
    const f = await docxFixture(number), now = new Date(), attempts = app.get(PreviewAttemptService);
    const data = { userId: f.userId, ingestionId: f.id, startedAt: now, finishedAt: now, leaseExpiresAt: new Date(+now + 120000),
      status: 'SUCCEEDED' as const, classificationRuleVersion: 'title-v1', classificationReason: 'NO_TITLE' };
    const old = await repository.db.ingestionPreviewAttempt.create({ data });
    const { attemptId } = await attempts.begin(f.userId, f.id);
    expect((await read(f, attemptId)).data.state).toBe('NOT_AVAILABLE');
    await attempts.finish(f.userId, f.id, attemptId, { state: 'MANUAL_REQUIRED', reason: 'TIMEOUT', retryable: true });
    expect((await read(f, attemptId)).data.state).toBe('NOT_AVAILABLE');
    const interrupted = await repository.db.ingestionPreviewAttempt.create({ data: { userId: f.userId, ingestionId: f.id,
      startedAt: new Date(+now - 120000), finishedAt: now, leaseExpiresAt: now, status: 'INTERRUPTED' } });
    expect((await read(f, interrupted.id)).data.state).toBe('NOT_AVAILABLE');
    const saved = await repository.db.ingestionPreviewAttempt.findUniqueOrThrow({ where: { id: await preview(f) } });
    const copy = await repository.db.ingestionPreviewAttempt.create({ data: { ...data, matchSnapshot: saved.matchSnapshot } });
    const response = await read(f, copy.id);
    expect(response.status).toBe(500); expect(response.raw.includes(number)).toBe(false);
    expect((await read(f, old.id)).data).toEqual({ attemptId: old.id, state: 'NOT_RECORDED', match: null });
  });
});
