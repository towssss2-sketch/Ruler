import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruler_client/domain/online.dart';
import 'package:ruler_client/domain/saved_match.dart';
import 'package:ruler_client/infrastructure/memory_experience.dart';
import 'package:ruler_client/infrastructure/memory_ingestion.dart';
import 'package:ruler_client/infrastructure/memory_ingestion_preview.dart';
import 'package:ruler_client/presentation/saved_match_dialog.dart';
import 'api_fixture.dart';
import 'ingestion_fixture.dart';
import 'ingestion_file_api_fixture.dart' show attachment;
import 'online_widget_test.dart' as online;
import 'online_widget_test.dart' show tap;
import 'online_evidence.dart';
import 'preview_attempt_fixture.dart';
import 'preview_attempt_widget_test.dart' show open, historyTap;

const attempt = '00000000-0000-4000-8000-000000000001';
const number = '(2026)虚构民初90号';
const candidate = {
  'id': '00000000-0000-4000-8000-000000000002',
  'caseNo': number,
  'court': '虚构甲法院',
};
Map<String, Object?> row({
  String state = 'RECORDED',
  Map<String, Object?> change = const {},
}) => {
  'attemptId': attempt,
  'state': state,
  'match': state == 'RECORDED'
      ? <String, Object?>{
          'ruleVersion': 'case-no-v1',
          'requiresConfirmation': true,
          'result': 'SINGLE',
          'candidates': [candidate],
          ...change,
        }
      : null,
};

class MatchSession extends IngestionFixture {
  @override
  ResponseBody handle(RequestOptions r) {
    if (!expire && r.path.endsWith('/preview-attempts')) {
      return reply(attemptPage());
    }
    if (!expire && r.path.endsWith('/match')) return reply(row());
    return super.handle(r);
  }
}

class MatchFixture extends AttemptFixture implements SavedMatches {
  MatchFixture() {
    status = 'SUCCEEDED';
  }
  Completer<SavedMatch>? matchGate;
  bool failMatch = false;
  MatchOutcome outcome = MatchOutcome.multiple;
  String? selected;
  @override
  Future<SavedMatch> match(String id, String attemptId) async {
    selected = attemptId;
    if (matchGate != null) return matchGate!.future;
    if (failMatch) throw const ApiFailure('读取匹配失败');
    return SavedMatch(
      attemptId,
      outcome,
      outcome == MatchOutcome.multiple
          ? [
              (id: '1', caseNo: number, court: '虚构甲法院'),
              (id: '2', caseNo: number, court: '虚构乙法院'),
            ]
          : [],
    );
  }
}

void main() {
  setUpAll(prepareOnlineFont);
  test('指定尝试只读 GET，核对身份、版本、人工确认与候选数量组合', () async {
    final f = AttemptProtocol()..response = row();
    addTearDown(f.session.close);
    await f.login();
    final saved = await f.api.match('a/b', attempt);
    expect(saved.candidates.single.caseNo, number);
    expect(f.requests.last.method, 'GET');
    expect(
      f.requests.last.path,
      '/ingestion/a%2Fb/preview-attempts/$attempt/match',
    );
    expect(f.requests.last.queryParameters, isEmpty);
    expect(f.requests.last.data, isNull);
    for (final bad in [
      {...row(), 'attemptId': candidate['id']},
      {...row(), 'state': 'CHANGED'},
      row(state: 'unknown'),
      row(change: {'ruleVersion': 'case-no-v2'}),
      row(change: {'requiresConfirmation': false}),
      row(change: {'result': 'NO_MATCH'}),
      row(change: {'result': 'MULTIPLE'}),
      row(change: {'candidates': []}),
      row(
        change: {
          'result': 'MULTIPLE',
          'candidates': [candidate, candidate],
        },
      ),
      row(
        change: {
          'result': 'MULTIPLE',
          'candidates': List.filled(21, candidate),
        },
      ),
      for (final field in [
        {'court': ' '},
        {'caseNo': '123'},
        {'id': 'bad'},
      ])
        row(
          change: {
            'candidates': [
              {...candidate, ...field},
            ],
          },
        ),
    ]) {
      f.response = bad;
      await expectLater(f.api.match('a', attempt), throwsA(isA<ApiFailure>()));
    }
  });
  test('状态与超限分开显示，拒绝会话结束后的响应', () async {
    final f = AttemptProtocol();
    addTearDown(f.session.close);
    await f.login();
    for (final entry in {
      'CHANGED': MatchOutcome.changed,
      'NOT_RECORDED': MatchOutcome.notRecorded,
      'NOT_AVAILABLE': MatchOutcome.notAvailable,
    }.entries) {
      f.response = row(state: entry.key);
      expect((await f.api.match('a', attempt)).outcome, entry.value);
    }
    for (final entry in {
      'NO_NUMBER': MatchOutcome.noNumber,
      'NO_MATCH': MatchOutcome.noMatch,
      'NUMBER_LIMIT': MatchOutcome.numberLimit,
      'CASE_LIMIT': MatchOutcome.caseLimit,
    }.entries) {
      f.response = row(change: {'result': entry.key, 'candidates': []});
      expect((await f.api.match('a', attempt)).outcome, entry.value);
    }
    f.gate = Completer<void>();
    final pending = expectLater(
      f.api.match('a', attempt),
      throwsA(isA<ApiFailure>()),
    );
    await Future<void>.delayed(Duration.zero);
    f.session.close();
    f.gate!.complete();
    await pending;
  });
  test('离线案例按实际提取绑定，新增案件后旧列表隐藏，关闭体验不保留', () async {
    final cases = MemoryExperience(),
        inbox = MemoryIngestion(),
        api = MemoryIngestionPreview(inbox, cases);
    final id = (await inbox.addFileExample()).id;
    final a = await api.preview(id);
    expect((await api.match(id, a.attemptId)).outcome, MatchOutcome.noMatch);
    await cases.create('（2026）虚构民初90号', '测试', '虚构甲法院');
    expect((await api.match(id, a.attemptId)).outcome, MatchOutcome.changed);
    final b = await api.preview(id);
    expect((await api.match(id, b.attemptId)).candidates.single.court, '虚构甲法院');
    await cases.create(number, '测试', '虚构乙法院');
    expect((await api.match(id, b.attemptId)).candidates, isEmpty);
    final c = await api.preview(id);
    expect((await api.match(id, c.attemptId)).outcome, MatchOutcome.multiple);
    await expectLater(
      MemoryIngestionPreview(inbox, cases).match(id, c.attemptId),
      throwsA(isA<ApiFailure>()),
    );
    expect((await inbox.detail(id)).status, 'PENDING_MATCH');
  });
  testWidgets('第二页选择所点尝试，同号多院需核对，变化或失败清空，晚到结果不覆盖', (tester) async {
    final f = MatchFixture()..total = 21;
    await open(tester, f);
    await historyTap(tester, '下一页');
    await historyTap(tester, '查看案号匹配');
    expect(f.selected, 'fixture-20');
    expect(find.text('虚构甲法院'), findsOneWidget);
    expect(find.text('虚构乙法院'), findsOneWidget);
    await captureOnline(tester, fileName: 'client-saved-match.png');
    final gate = Completer<SavedMatch>();
    f.matchGate = gate;
    await tester.tap(find.text('刷新匹配'));
    await tester.pump();
    expect(find.text('虚构甲法院'), findsNothing);
    f.matchGate = null;
    f.outcome = MatchOutcome.changed;
    await tap(tester, '刷新匹配');
    gate.complete(SavedMatch('fixture-20', MatchOutcome.noNumber));
    await tester.pumpAndSettle();
    expect(find.textContaining('候选案件已变化'), findsOneWidget);
    f.failMatch = true;
    await tap(tester, '刷新匹配');
    expect(find.text('读取匹配失败'), findsOneWidget);
    expect(find.textContaining('候选案件已变化'), findsNothing);
    f.failMatch = false;
    f.outcome = MatchOutcome.notRecorded;
    await tap(tester, '重新加载');
    expect(find.textContaining('旧版未保存'), findsOneWidget);
    await tap(tester, '返回记录');
    expect(find.text('第 2 页 · 共 21 条'), findsOneWidget);
    expect(f.calls, 0);
    expect(f.assigned.attempts, 0);
    f.status = 'RUNNING';
    await tap(tester, '刷新记录');
    expect(find.text('查看案号匹配'), findsNothing);
  });
  testWidgets('刷新匹配遇到会话过期，关闭弹窗并清除授权案件', (tester) async {
    final f = MatchSession()
      ..entries.add({...ingestionRow(), 'file': attachment()});
    await online.start(tester, f);
    await online.login(tester);
    await tester.tap(find.byTooltip('材料待定区'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('提取记录'));
    await tester.pumpAndSettle();
    await tap(tester, '提取记录');
    await historyTap(tester, '查看案号匹配');
    expect(find.text('虚构甲法院'), findsOneWidget);
    f.expire = true;
    await tap(tester, '刷新匹配');
    expect(find.byType(SavedMatchDialog), findsNothing);
    expect(find.text('虚构甲法院'), findsNothing);
    expect(find.text('测试账号登录'), findsOneWidget);
  });
}
