import '../domain/case_fields.dart';
import '../domain/online.dart';
import '../domain/saved_match.dart';
import 'api_session.dart';

const _invalid = ApiFailure('案号匹配记录格式异常，请刷新重试。');
final _uuid = RegExp(r'^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$');

SavedMatch readSavedMatch(Object? data, String attemptId) {
  final row = jsonObject(data);
  if (row['attemptId'] != attemptId ||
      !_uuid.hasMatch(attemptId) ||
      !row.containsKey('match')) {
    throw _invalid;
  }
  if (row['state'] != 'RECORDED') {
    if (row['match'] != null) throw _invalid;
    return SavedMatch(attemptId, switch (row['state']) {
      'CHANGED' => MatchOutcome.changed,
      'NOT_RECORDED' => MatchOutcome.notRecorded,
      'NOT_AVAILABLE' => MatchOutcome.notAvailable,
      _ => throw _invalid,
    });
  }
  final match = jsonObject(row['match']), items = match['candidates'];
  if (match['ruleVersion'] != 'case-no-v1' ||
      match['requiresConfirmation'] != true ||
      items is! List ||
      items.length > 20) {
    throw _invalid;
  }
  final outcome = switch (match['result']) {
    'NO_NUMBER' when items.isEmpty => MatchOutcome.noNumber,
    'NO_MATCH' when items.isEmpty => MatchOutcome.noMatch,
    'SINGLE' when items.length == 1 => MatchOutcome.single,
    'MULTIPLE' when items.length > 1 => MatchOutcome.multiple,
    'NUMBER_LIMIT' when items.isEmpty => MatchOutcome.numberLimit,
    'CASE_LIMIT' when items.isEmpty => MatchOutcome.caseLimit,
    _ => throw _invalid,
  };
  final ids = <String>{}, numbers = <String>{}, rows = <MatchCandidate>[];
  for (final raw in items) {
    final item = jsonObject(raw);
    final id = jsonText(item, 'id'),
        number = jsonText(item, 'caseNo'),
        court = jsonText(item, 'court');
    if (!_uuid.hasMatch(id) ||
        !ids.add(id) ||
        normalizeCaseNumber(number) != number ||
        validateCaseNumber(number) != null ||
        court.trim().isEmpty ||
        court.runes.length > 128) {
      throw _invalid;
    }
    numbers.add(number);
    if (numbers.length > 10) throw _invalid;
    rows.add((id: id, caseNo: number, court: court));
  }
  return SavedMatch(attemptId, outcome, rows);
}
