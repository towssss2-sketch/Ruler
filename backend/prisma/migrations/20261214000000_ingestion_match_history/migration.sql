-- NULL 表示历史上没有记录，绝不按今天的案件回填。沿用提取尝试的终态不可变触发器。
ALTER TABLE "IngestionPreviewAttempt" ADD COLUMN "matchSnapshot" BYTEA,
  ADD CONSTRAINT "preview_match_snapshot" CHECK (
    "matchSnapshot" IS NULL OR
    ("status" = 'SUCCEEDED' AND "classificationRuleVersion" IS NOT NULL
      AND octet_length("matchSnapshot") BETWEEN 33 AND 4096
      AND substring("matchSnapshot" FROM 1 FOR 4) = decode('47434d31', 'hex'))
  );
