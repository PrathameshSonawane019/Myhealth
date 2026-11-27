import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

const berlinZone = 'Europe/Berlin';

class BerlinClock {
  BerlinClock({DateTime Function()? now}) : _now = now ?? DateTime.now {
    zones.initializeTimeZones();
    _location = tz.getLocation(berlinZone);
  }

  final DateTime Function() _now;
  late final tz.Location _location;

  DateTime get now => _now().toUtc();
  tz.TZDateTime local(DateTime instant) =>
      tz.TZDateTime.from(instant, _location);
  String get today => dayOf(now);
  int get minuteOfDay => minuteAt(now);
  int minuteAt(DateTime instant) {
    final time = local(instant);
    return time.hour * 60 + time.minute;
  }

  String dayOf(DateTime instant) {
    final time = local(instant);
    return civilDay(time);
  }

  static String civilDay(DateTime date) =>
      date.toIso8601String().split('T').first;

  static DateTime parseDay(String day) {
    final parsed = DateTime.tryParse('${day}T00:00:00Z');
    if (parsed == null || civilDay(parsed) != day) {
      throw const RuleViolation('Choose a valid date.');
    }
    return parsed;
  }

  static String shiftDay(String day, int days) =>
      civilDay(parseDay(day).add(Duration(days: days)));

  DateTime instantOn(String day, int minute) {
    final date = parseDay(day);
    if (minute < 0 || minute >= 1440) {
      throw const RuleViolation('Choose a valid time.');
    }
    final time = tz.TZDateTime(
      _location,
      date.year,
      date.month,
      date.day,
      minute ~/ 60,
      minute % 60,
    );
    if (time.hour * 60 + time.minute != minute) {
      throw const RuleViolation(
        'That time is skipped by the Berlin clock change. Choose another time.',
      );
    }
    return time.toUtc();
  }

  DateTime get nextMidnight => instantOn(shiftDay(today, 1), 0);
}

class RuleViolation implements Exception {
  const RuleViolation(this.message);
  final String message;
}

double? parseDecimal(String input) {
  final normalized = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(normalized)) {
    return null;
  }
  final value = double.tryParse(normalized);
  return value != null && value.isFinite ? value : null;
}

String amountText(num value) {
  final rounded = value.toStringAsFixed(2);
  return rounded.replaceFirst(RegExp(r'\.?0+$'), '');
}

enum StoreMode { personal, fixtures }

enum Metric {
  weight('Weight', 'kg'),
  age('Reported age', 'years'),
  height('Height', 'cm'),
  waist('Waist', 'cm'),
  fat('Estimated body fat', '%'),
  muscle('Estimated skeletal muscle', 'kg'),
  chest('Chest', 'cm'),
  hip('Hip', 'cm'),
  arm('Arm', 'cm'),
  thigh('Thigh', 'cm');

  const Metric(this.label, this.unit);
  final String label;
  final String unit;
}

class Measurement {
  const Measurement(
    this.metric,
    this.value,
    this.day,
    this.source, {
    this.id,
    this.correctionOf,
  });
  final Metric metric;
  final double value;
  final String day;
  final String source;
  final String? id, correctionOf;
  String get display =>
      '${amountText(value)}${metric.unit == '%' ? '' : ' '}${metric.unit}';
}

class Targets {
  const Targets({
    this.energy,
    this.protein,
    this.water,
    this.activity,
    this.bedtime,
  });

  final int? energy;
  final int? protein;
  final int? water;
  final int? activity;
  final int? bedtime;

  bool get isEmpty => [
    energy,
    protein,
    water,
    activity,
    bedtime,
  ].every((value) => value == null);
}

class Goal {
  const Goal({
    required this.primary,
    this.stretch,
    required this.checkpoint,
    this.approvedAt,
  });
  final double primary;
  final double? stretch;
  final String checkpoint;
  final DateTime? approvedAt;
}

enum TrainingFocus {
  general('General'),
  upper('Upper body'),
  lower('Lower body');

  const TrainingFocus(this.label);
  final String label;
}

class Routine {
  const Routine({
    required this.gym,
    required this.days,
    this.start,
    this.minutes,
    this.focus = TrainingFocus.general,
    this.experience = '',
    this.equipment = '',
    this.diet = '',
    this.cooking = '',
    this.shopping = '',
    this.morningEnd = 720,
  });

  final String gym;
  final Set<int> days;
  final int? start;
  final int? minutes;
  final TrainingFocus focus;
  final String experience, equipment, diet, cooking, shopping;
  final int morningEnd;
}

enum StartingSymptoms { noPain, reported, unknown }

class Profile {
  const Profile({
    required this.name,
    required this.step,
    required this.deferred,
    required this.goal,
    required this.routine,
    required this.confirmedRoutine,
    required this.targets,
    required this.waterPreset,
    required this.restrictions,
  });

  final String name;
  final int step;
  final bool deferred;
  final Goal goal;
  final Routine routine;
  final bool confirmedRoutine;
  final Targets targets;
  final int? waterPreset;
  final String restrictions;
  bool get setupComplete => step >= 4;
}

enum CheckField {
  body('Body'),
  mood('Mood'),
  hunger('Hunger');

  const CheckField(this.label);
  final String label;
  Iterable<CheckChoice> get choices =>
      CheckChoice.values.where((choice) => choice.field == this);
}

enum CheckChoice {
  bodyGood(CheckField.body, 'Good'),
  sore(CheckField.body, 'Sore'),
  tired(CheckField.body, 'Tired'),
  pain(CheckField.body, 'Pain or strain'),
  moodGood(CheckField.mood, 'Good'),
  okay(CheckField.mood, 'Okay'),
  stressed(CheckField.mood, 'Stressed'),
  low(CheckField.mood, 'Low'),
  notHungry(CheckField.hunger, 'Not hungry'),
  comfortable(CheckField.hunger, 'Comfortable'),
  hungry(CheckField.hunger, 'Hungry'),
  veryHungry(CheckField.hunger, 'Very hungry');

  const CheckChoice(this.field, this.label);
  final CheckField field;
  final String label;
}

class CheckIn {
  const CheckIn(this.answers, this.dismissed);
  final Map<CheckField, CheckChoice> answers;
  final bool dismissed;

  bool leadsToday(int minute, int morningEnd) =>
      minute < morningEnd && answers.isEmpty && !dismissed;
}

enum BodyArea {
  knee('Knee', TrainingFocus.lower),
  ankle('Ankle or foot', TrainingFocus.lower),
  hip('Hip or leg', TrainingFocus.lower),
  shoulder('Shoulder', TrainingFocus.upper),
  arm('Arm or elbow', TrainingFocus.upper),
  wrist('Wrist or hand', TrainingFocus.upper),
  back('Back', TrainingFocus.general),
  neck('Neck', TrainingFocus.general),
  other('Other area', TrainingFocus.general),
  unsure('Unsure', TrainingFocus.general);

  const BodyArea(this.label, this.focus);
  final String label;
  final TrainingFocus focus;
}

enum BodySide {
  left('Left'),
  right('Right'),
  both('Both'),
  center('Center'),
  unsure('Unsure');

  const BodySide(this.label);
  final String label;
}

enum Trigger {
  stairs('Walking down stairs'),
  walking('Walking'),
  lifting('Lifting'),
  bending('Bending'),
  exercise('During exercise'),
  rest('At rest'),
  other('Other'),
  unsure('Unsure');

  const Trigger(this.label);
  final String label;
}

enum Impact {
  none('No effect'),
  limited('Movement limited'),
  stops('I stopped the movement');

  const Impact(this.label);
  final String label;
}

enum IssueUpdate {
  reported('Reported'),
  better('Better'),
  same('Same'),
  worse('Worse'),
  resolved('Resolved'),
  impact('Movement impact');

  const IssueUpdate(this.label);
  final String label;
  static const quick = [better, same, worse, resolved];
}

class IssueInput {
  const IssueInput({
    required this.area,
    required this.side,
    required this.trigger,
    this.onsetDay,
    this.severity,
    this.impact,
    this.note = '',
    this.origin = 'today',
    this.previousIssueId,
    this.workoutId,
    this.exerciseKey,
  });

  final BodyArea area;
  final BodySide side;
  final Trigger trigger;
  final String? onsetDay;
  final int? severity;
  final Impact? impact;
  final String note, origin;
  final String? previousIssueId;
  final String? workoutId, exerciseKey;
}

class Issue {
  const Issue({
    required this.id,
    required this.input,
    required this.createdAt,
    required this.latest,
    required this.impact,
    required this.resolvedAt,
  });

  final String id;
  final IssueInput input;
  final DateTime createdAt;
  final IssueUpdate latest;
  final Impact? impact;
  final DateTime? resolvedAt;
  bool get active => resolvedAt == null;
  String get areaLabel {
    final label = input.area.label.toLowerCase();
    return switch (input.side) {
      BodySide.left || BodySide.right => '${input.side.label} $label',
      BodySide.both => '$label · both sides',
      BodySide.center || BodySide.unsure => input.area.label,
    };
  }
}

class IssueEvent {
  const IssueEvent(this.kind, this.at, this.detail);
  final IssueUpdate kind;
  final DateTime at;
  final String? detail;
}

enum ActionStatus {
  planned('Planned'),
  moved('Moved'),
  done('Done'),
  partial('Partial'),
  missed('Missed'),
  rested('Rest day');

  const ActionStatus(this.label);
  final String label;
}

class Movement {
  const Movement({
    required this.id,
    required this.gym,
    required this.focus,
    required this.status,
    this.minutes,
    this.start,
  });
  final String id, gym;
  final TrainingFocus focus;
  final ActionStatus status;
  final int? minutes, start;
  bool get awaitsReview =>
      status == ActionStatus.planned ||
      status == ActionStatus.moved ||
      status == ActionStatus.partial;
  String get title =>
      status == ActionStatus.rested ? 'Rest day' : '$gym session';
}

class DayPlan {
  const DayPlan({
    required this.id,
    required this.day,
    required this.revision,
    required this.createdAt,
    required this.reason,
    required this.movement,
    this.source = 'routine',
  });
  final String id, day, reason, source;
  final int revision;
  final DateTime createdAt;
  final Movement? movement;
}

enum PlanChange {
  shorten('Shorter session'),
  move('Move today'),
  rest('Rest today');

  const PlanChange(this.label);
  final String label;
}

// Rule v1. Unknown and general movement scopes overlap every active issue.
Issue? relevantIssue(Movement? movement, Iterable<Issue> issues) {
  if (movement == null || movement.status == ActionStatus.rested) return null;
  for (final issue in issues) {
    final area = issue.input.area.focus;
    if (issue.active &&
        (area == TrainingFocus.general ||
            movement.focus == TrainingFocus.general ||
            movement.focus == area)) {
      return issue;
    }
  }
  return null;
}

enum MovementReview { issue, newReport, restrictions, ready, finished }

class MovementDecision {
  const MovementDecision(this.review, [this.issue]);
  final MovementReview review;
  final Issue? issue;
  bool get canRecommend => review == MovementReview.ready;
}

MovementDecision movementDecision(
  Movement? movement,
  List<Issue> activeIssues,
  CheckIn checkIn,
  String restrictions, {
  required bool reportedToday,
  bool revising = false,
}) {
  if (movement == null ||
      movement.status == ActionStatus.rested ||
      (!revising && !movement.awaitsReview)) {
    return const MovementDecision(MovementReview.finished);
  }
  final issue = relevantIssue(movement, activeIssues);
  if (issue != null) return MovementDecision(MovementReview.issue, issue);
  if (checkIn.answers[CheckField.body] == CheckChoice.pain && !reportedToday) {
    return const MovementDecision(MovementReview.newReport);
  }
  if (restrictions.isNotEmpty) {
    return const MovementDecision(MovementReview.restrictions);
  }
  return const MovementDecision(MovementReview.ready);
}

class WaterEntry {
  const WaterEntry(this.id, this.amount, this.day, this.at);
  final String id, day;
  final int amount;
  final DateTime at;
}
