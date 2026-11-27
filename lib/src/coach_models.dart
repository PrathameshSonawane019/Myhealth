import 'ai_contracts.dart';
import 'food.dart';

enum CoachStatus { pending, failed, complete }

enum ProposalStatus { pending, applied, dismissed, stale }

enum CoachFeedback { worked, tooMuchPrep }

class CoachTurn {
  const CoachTurn({
    required this.id,
    required this.day,
    required this.intent,
    required this.text,
    required this.status,
    required this.evidence,
    this.error,
    this.reply,
    this.proposalId,
    this.proposalStatus,
    this.feedback,
  });
  final String id, day, text;
  final CoachIntent intent;
  final CoachStatus status;
  final Map<String, String> evidence;
  final String? error, proposalId;
  final CoachReply? reply;
  final ProposalStatus? proposalStatus;
  final CoachFeedback? feedback;
}

class WeekEvidence {
  const WeekEvidence(this.start, this.end, this.facts);
  final String start, end;
  final Map<String, String> facts;
}

enum ExtractionStatus { pending, failed, review }

class ExtractionAttempt {
  const ExtractionAttempt({
    required this.id,
    required this.status,
    this.error,
    this.extraction,
    this.text,
  });
  final String id;
  final ExtractionStatus status;
  final String? error, text;
  final FoodExtraction? extraction;
}

class CoachApplyResult {
  const CoachApplyResult(this.status, {this.slot});
  final ProposalStatus status;
  final MealSlot? slot;
}
