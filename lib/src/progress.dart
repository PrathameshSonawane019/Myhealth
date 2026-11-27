import 'domain.dart';
import 'training.dart';

class TrendPoint {
  const TrendPoint(this.day, this.value, this.detail);
  final String day, detail;
  final double value;
}

class MeasurementTrend {
  const MeasurementTrend(this.observations, this.series);
  final List<Measurement> observations;
  final List<TrendPoint> series;

  factory MeasurementTrend.fromHistory(
    List<Measurement> history,
    Metric metric,
    String start,
    String end,
  ) {
    final daily = <String, Measurement>{};
    for (final record in history) {
      if (record.metric == metric && record.day.compareTo(end) <= 0) {
        daily.putIfAbsent(record.day, () => record);
      }
    }
    final dates = daily.keys.toList()..sort();
    final window = dates
        .where((day) => day.compareTo(start) >= 0)
        .map((day) => daily[day]!)
        .toList();
    if (metric != Metric.weight) {
      return MeasurementTrend(window, [
        for (final record in window)
          TrendPoint(record.day, record.value, record.source),
      ]);
    }
    final smoothed = <TrendPoint>[];
    var first = 0;
    var total = 0.0;
    for (var index = 0; index < dates.length; index++) {
      final day = dates[index];
      total += daily[day]!.value;
      final earliest = BerlinClock.shiftDay(day, -6);
      while (dates[first].compareTo(earliest) < 0) {
        total -= daily[dates[first++]]!.value;
      }
      final count = index - first + 1;
      if (day.compareTo(start) >= 0 && count >= 3) {
        smoothed.add(
          TrendPoint(
            day,
            total / count,
            '7-day average · $count weigh-in days',
          ),
        );
      }
    }
    return MeasurementTrend(window, smoothed);
  }
}

class StrengthSeries {
  const StrengthSeries(this.exercise, this.points);
  final Exercise exercise;
  final List<TrendPoint> points;
}

class BodyCheck {
  const BodyCheck(this.day, this.answer);
  final String day;
  final CheckChoice answer;
}

class MovementCoverage {
  const MovementCoverage(
    this.planned,
    this.done,
    this.partial,
    this.missed,
    this.sets,
    this.walks,
    this.walkTime,
  );
  final int planned, done, partial, missed, sets, walks;
  final Duration walkTime;
}

class ProgressPhoto {
  const ProgressPhoto(this.id, this.day, this.mediaKey);
  final String id, day, mediaKey;
}
