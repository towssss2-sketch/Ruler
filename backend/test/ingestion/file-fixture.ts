import { DOCX_MIME } from '../../src/modules/ingestion/extraction/extraction-result';
import { fictionalDocx } from './text-fixtures';
import { createHash } from 'node:crypto';
import { login, register, request } from '../auth/fixture';
import { content, uploadInput } from '../document/fixture';
import { storageFetch } from '../storage/minio-fixture';
import { IngestionOffer } from '../../src/modules/ingestion/ingestion-file-upload.service';

/** 真正向本次隔离 MinIO 桶直传虚构字节，签名不输出到断言。 */
export async function fileOffer(access: string, name = '虚构待定.pdf', bytes: Buffer = content): Promise<IngestionOffer> {
  const result = await request('/ingestion/files/presign', uploadInput({ fileName: name, sizeBytes: bytes.length,
    contentMd5: createHash('md5').update(bytes).digest('base64') }), access);
  expect(result.status).toBe(201);
  const signed = result.data as unknown as IngestionOffer;
  const upload = await storageFetch(signed.url, { method: 'PUT', headers: signed.headers, body: Uint8Array.from(bytes) });
  expect(upload.status).toBe(200); await upload.arrayBuffer(); return signed;
}

/** 只提供票据 ID，不允许客户端声明内容指纹或正式对象路径。 */
export function complete(access: string, uploadId: string): ReturnType<typeof request> {
  return request('/ingestion/files', { uploadId }, access);
}

/** 虚构 DOCX 注册、登录、签名直传及文件登记。 */
export async function docxFixture(text: string): Promise<{ userId: string; access: string; id: string; email: string }> {
  const owner = await register(), access = (await login(owner)).accessToken, bytes = fictionalDocx(text);
  const offer = await request('/ingestion/files/presign', uploadInput({ fileName: '虚构分类.docx', mimeType: DOCX_MIME,
    sizeBytes: bytes.length, contentMd5: createHash('md5').update(bytes).digest('base64') }), access);
  expect(offer.status).toBe(201);
  const upload = await storageFetch(offer.data.url as string, { method: 'PUT', headers: offer.data.headers as Record<string, string>, body: Uint8Array.from(bytes) });
  expect(upload.status).toBe(200); await upload.arrayBuffer();
  const received = await complete(access, offer.data.uploadId as string); expect(received.status).toBe(201);
  return { userId: owner.id, access, id: received.data.id as string, email: owner.email };
}
