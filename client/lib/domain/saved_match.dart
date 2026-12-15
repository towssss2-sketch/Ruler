typedef MatchCandidate = ({String id, String caseNo, String court});

enum MatchOutcome {
  notRecorded,
  notAvailable,
  changed,
  noNumber,
  noMatch,
  single,
  multiple,
  numberLimit,
  caseLimit,
}

/// 仅供历史复核。候选不是归档凭证。
class SavedMatch {
  SavedMatch(
    this.attemptId,
    this.outcome, [
    List<MatchCandidate> rows = const [],
  ]) : candidates = List.unmodifiable(rows);
  final String attemptId;
  final MatchOutcome outcome;
  final List<MatchCandidate> candidates;
}

abstract interface class SavedMatches {
  Future<SavedMatch> match(String id, String attemptId);
}
