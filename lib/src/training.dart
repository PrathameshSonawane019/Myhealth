import 'domain.dart';

enum ActivityStatus {
  running('In progress'),
  paused('Paused'),
  done('Done'),
  partial('Partial');

  const ActivityStatus(this.label);
  final String label;
  bool get active => this == running || this == paused;
}

class ActivityTimer {
  const ActivityTimer(this.accumulatedMs, this.runningSince);
  final int accumulatedMs;
  final DateTime? runningSince;

  Duration at(DateTime now) {
    final since = runningSince;
    final running = since == null || now.isBefore(since)
        ? Duration.zero
        : now.difference(since);
    return Duration(milliseconds: accumulatedMs) + running;
  }
}

enum Exercise {
  chestPress('Machine chest press', 'Chest press machine', TrainingFocus.upper),
  row('Seated row', 'Cable or row machine', TrainingFocus.upper),
  pulldown('Lat pulldown', 'Pulldown machine', TrainingFocus.upper),
  shoulderPress(
    'Machine shoulder press',
    'Shoulder press machine',
    TrainingFocus.upper,
  ),
  legPress('Leg press', 'Leg press machine', TrainingFocus.lower),
  legCurl('Seated leg curl', 'Leg curl machine', TrainingFocus.lower),
  calfRaise('Standing calf raise', 'Stable support', TrainingFocus.lower),
  floorPress('Dumbbell floor press', 'Dumbbells', TrainingFocus.upper),
  bandRow('Resistance band row', 'Resistance band', TrainingFocus.upper),
  dumbbellShoulderPress(
    'Dumbbell shoulder press',
    'Dumbbells',
    TrainingFocus.upper,
  ),
  chairStand('Chair sit-to-stand', 'Stable chair', TrainingFocus.lower),
  bridge('Glute bridge', 'Exercise mat', TrainingFocus.lower),
  seatedCalfRaise('Seated calf raise', 'Stable chair', TrainingFocus.lower);

  const Exercise(this.label, this.equipment, this.focus);
  final String label, equipment;
  final TrainingFocus focus;

  List<Exercise> get substitutes => switch (this) {
    chestPress => [floorPress],
    floorPress => [chestPress],
    row || pulldown => [bandRow],
    bandRow => [row, pulldown],
    shoulderPress => [dumbbellShoulderPress],
    dumbbellShoulderPress => [shoulderPress],
    legPress => [chairStand],
    chairStand => [legPress],
    legCurl => [bridge],
    bridge => [legCurl],
    calfRaise => [seatedCalfRaise],
    seatedCalfRaise => [calfRaise],
  };
}

class WorkoutTemplate {
  const WorkoutTemplate(
    this.key,
    this.exercises,
    this.sets,
    this.reps,
    this.restSeconds,
  );
  final String key;
  final List<Exercise> exercises;
  final int sets, reps, restSeconds;

  factory WorkoutTemplate.forMovement(Movement movement) {
    final exercises = switch (movement.focus) {
      TrainingFocus.upper => [
        Exercise.chestPress,
        Exercise.row,
        Exercise.pulldown,
        Exercise.shoulderPress,
      ],
      TrainingFocus.lower => [
        Exercise.legPress,
        Exercise.legCurl,
        Exercise.calfRaise,
      ],
      TrainingFocus.general => [
        Exercise.chestPress,
        Exercise.row,
        Exercise.legPress,
        Exercise.legCurl,
      ],
    };
    final compact = (movement.minutes ?? 35) < 20;
    return WorkoutTemplate(
      'starter-v1-${movement.focus.name}${compact ? '-short' : ''}',
      compact ? exercises.take(2).toList() : exercises,
      compact ? 2 : 3,
      8,
      75,
    );
  }

  static int? shorterMinutes(Movement movement) =>
      (movement.minutes ?? 35) < 20 ? null : 15;
}

class SessionExercise {
  const SessionExercise(
    this.id,
    this.exercise,
    this.original,
    this.targetSets,
    this.targetReps,
    this.restSeconds,
    this.skipped,
  );
  final String id;
  final Exercise exercise, original;
  final int targetSets, targetReps, restSeconds;
  final bool skipped;
}

class LoggedSet {
  const LoggedSet(
    this.id,
    this.exerciseId,
    this.exercise,
    this.number,
    this.reps,
    this.loadKg,
    this.at,
  );
  final String id, exerciseId;
  final Exercise exercise;
  final int number, reps;
  final double? loadKg;
  final DateTime at;
}

class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.day,
    required this.actionId,
    required this.gym,
    required this.focus,
    required this.status,
    required this.startedAt,
    required this.revision,
    required this.timer,
    required this.exercises,
    required this.sets,
    this.endedAt,
    this.restDeadline,
    this.pausedRestMs = 0,
  });
  final String id, day, actionId, gym;
  final TrainingFocus focus;
  final ActivityStatus status;
  final DateTime startedAt;
  final DateTime? endedAt, restDeadline;
  final int revision, pausedRestMs;
  final ActivityTimer timer;
  final List<SessionExercise> exercises;
  final List<LoggedSet> sets;

  int loggedFor(SessionExercise exercise) =>
      sets.where((set) => set.exerciseId == exercise.id).length;
  SessionExercise? get current => exercises
      .where(
        (exercise) =>
            !exercise.skipped && loggedFor(exercise) < exercise.targetSets,
      )
      .firstOrNull;
  bool get allSetsLogged => exercises.every(
    (exercise) =>
        !exercise.skipped && loggedFor(exercise) >= exercise.targetSets,
  );
  Duration restAt(DateTime now) {
    if (status == ActivityStatus.paused) {
      return Duration(milliseconds: pausedRestMs);
    }
    final deadline = restDeadline;
    return deadline == null || !deadline.isAfter(now)
        ? Duration.zero
        : deadline.difference(now);
  }
}

enum WalkEffort {
  easy('Easy'),
  steady('Steady'),
  hard('Hard');

  const WalkEffort(this.label);
  final String label;
}

class WalkSession {
  const WalkSession(
    this.id,
    this.day,
    this.status,
    this.targetMinutes,
    this.revision,
    this.timer, {
    this.effort,
  });
  final String id, day;
  final ActivityStatus status;
  final int targetMinutes, revision;
  final ActivityTimer timer;
  final WalkEffort? effort;
}

class TrainingDay {
  const TrainingDay(this.day, this.plan, this.workout, this.routineScheduled);
  final String day;
  final DayPlan? plan;
  final WorkoutSession? workout;
  final bool routineScheduled;
}
