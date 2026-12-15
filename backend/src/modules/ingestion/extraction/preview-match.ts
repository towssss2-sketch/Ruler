import { IngestionPreviewAttempt, Prisma } from '@prisma/client';
import { createHash } from 'node:crypto';
import { z } from 'zod';
import { EncryptionService } from '../../../encryption.service';
import { DocumentSuggestion } from './document-rules';

const LIMIT = 20;
const snapshot = z.object({
  ruleVersion: z.literal('case-no-v1'),
  numbers: z.array(z.string().regex(/^\([12]\d{3}\)[\p{Script=Han}\d]{1,60}号$/u)).max(10),
  result: z.enum(['NO_NUMBER', 'NO_MATCH', 'SINGLE', 'MULTIPLE', 'NUMBER_LIMIT', 'CASE_LIMIT']),
  digest: z.string().regex(/^[a-f0-9]{64}$/),
}).strict();
type Snapshot = z.infer<typeof snapshot>;
interface Candidate { id: string; caseNo: string; court: string }
type Identity = Pick<IngestionPreviewAttempt, 'id' | 'ingestionId' | 'userId'>;

export interface MatchView {
  attemptId: string;
  state: 'NOT_RECORDED' | 'NOT_AVAILABLE' | 'CHANGED' | 'RECORDED';
  match: null | {
    ruleVersion: Snapshot['ruleVersion']; result: Snapshot['result'];
    candidates: Candidate[]; requiresConfirmation: true;
  };
}

function context(row: Identity): string {
  return `IngestionPreviewAttempt:${row.userId}:${row.ingestionId}:${row.id}:matchSnapshot`;
}

/** 与案件列表一致，仅查本人未删除的精确案号。超限不展示部分候选或推断唯一。 */
async function lookup(tx: Prisma.TransactionClient, userId: string, numbers: string[], truncated: boolean):
Promise<{ result: Snapshot['result']; candidates: Candidate[] }> {
  if (truncated) return { result: 'NUMBER_LIMIT', candidates: [] };
  if (!numbers.length) return { result: 'NO_NUMBER', candidates: [] };
  const candidates = await tx.case.findMany({
    where: { ownerId: userId, deletedAt: null, caseNo: { in: numbers } },
    select: { id: true, caseNo: true, court: true }, orderBy: { id: 'asc' }, take: LIMIT + 1,
  });
  if (candidates.length > LIMIT) return { result: 'CASE_LIMIT', candidates: [] };
  return { result: candidates.length === 0 ? 'NO_MATCH' : candidates.length === 1 ? 'SINGLE' : 'MULTIPLE', candidates };
}

function digest(candidates: Candidate[]): string {
  return createHash('sha256').update(JSON.stringify(candidates.map(({ id, caseNo, court }) => [id, caseNo, court]))).digest('hex');
}

/** 密文绑定用户、原件和尝试。只保存复核所需案号与摘要，不复制案件或正文。 */
export async function recordMatch(tx: Prisma.TransactionClient, cipher: EncryptionService, row: Identity,
  suggestion: DocumentSuggestion): Promise<Uint8Array<ArrayBuffer>> {
  const numbers = suggestion.caseNumbersTruncated ? [] : suggestion.caseNumbers;
  const { result, candidates } = await lookup(tx, row.userId, numbers, suggestion.caseNumbersTruncated);
  const data = snapshot.parse({ ruleVersion: 'case-no-v1', numbers, result, digest: digest(candidates) });
  return cipher.encrypt(JSON.stringify(data), context(row));
}

/** 重读时只从当前授权查询取展示字段。任何增删、改号、改法院或替换均不沿用旧候选。 */
export async function readMatch(tx: Prisma.TransactionClient, cipher: EncryptionService, row: IngestionPreviewAttempt): Promise<MatchView> {
  const empty = { attemptId: row.id, match: null };
  if (row.status !== 'SUCCEEDED') return { ...empty, state: 'NOT_AVAILABLE' };
  if (!row.matchSnapshot) return { ...empty, state: 'NOT_RECORDED' };
  const stored = snapshot.parse(JSON.parse(cipher.decrypt(row.matchSnapshot, context(row))));
  const { result, candidates } = await lookup(tx, row.userId, stored.numbers, stored.result === 'NUMBER_LIMIT');
  if (result !== stored.result || digest(candidates) !== stored.digest) return { ...empty, state: 'CHANGED' };
  return { attemptId: row.id, state: 'RECORDED',
    match: { ruleVersion: stored.ruleVersion, result: stored.result, candidates, requiresConfirmation: true } };
}
