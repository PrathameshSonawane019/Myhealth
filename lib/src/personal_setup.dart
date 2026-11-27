part of 'store.dart';

class _PersonalSetup {
  const _PersonalSetup({
    required this.name,
    required this.gym,
    required this.diet,
    required this.goal,
    this.baselineDay,
    this.measurements = const {},
  });

  final String name, gym, diet;
  final Goal goal;
  final String? baselineDay;
  final Map<Metric, double> measurements;

  factory _PersonalSetup.load(String today) {
    const source = String.fromEnvironment('TRANSFORMATION_PERSONAL_SETUP');
    if (source.isEmpty) {
      return _PersonalSetup(
        name: 'Personal',
        gym: 'Gym',
        diet: '',
        goal: Goal(primary: 25, checkpoint: BerlinClock.shiftDay(today, 180)),
      );
    }

    try {
      final data = jsonDecode(source) as Map<String, Object?>;
      final name = (data['name'] as String).trim();
      final gym = (data['gym'] as String).trim();
      final diet = (data['diet'] as String).trim();
      final checkpoint = data['checkpoint'] as String;
      final baseline = data['baselineDay'] as String;
      final primary = (data['goal'] as num).toDouble();
      final stretch = (data['stretch'] as num?)?.toDouble();
      if (name.isEmpty ||
          gym.isEmpty ||
          !(primary > 0 && primary <= 100) ||
          (stretch != null && !(stretch > 0 && stretch <= 100))) {
        throw const FormatException();
      }
      BerlinClock.parseDay(checkpoint);
      BerlinClock.parseDay(baseline);
      final values = data['measurements'] as Map<String, Object?>;
      return _PersonalSetup(
        name: name,
        gym: gym,
        diet: diet,
        goal: Goal(primary: primary, stretch: stretch, checkpoint: checkpoint),
        baselineDay: baseline,
        measurements: {
          for (final entry in values.entries)
            Metric.values.byName(entry.key): (entry.value as num).toDouble(),
        },
      );
    } catch (_) {
      throw const RuleViolation('Check the private build profile settings.');
    }
  }
}
