part of 'app.dart';

enum _ProgressSignal { weight, waist, bodyFat, strength, energy }

class _ProgressScreen extends StatefulWidget {
  const _ProgressScreen();
  @override
  State<_ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<_ProgressScreen> {
  int _window = 14;
  _ProgressSignal _signal = _ProgressSignal.weight;
  Exercise? _exercise;

  @override
  Widget build(BuildContext context) {
    final end = _AppScope.watch(context).clock.today;
    final start = _window == 0
        ? '1900-01-01'
        : BerlinClock.shiftDay(end, 1 - _window);
    return _Data(
      query: ('progress', start, end),
      load: (store) async => (
        profile: await store.profile(),
        records: await store.measurements(),
        strength: await store.strengthBetween(start, end),
        body: await store.bodyChecksBetween(start, end),
        movement: await store.movementBetween(start, end),
      ),
      builder: (context, data) {
        final goal = data.profile.goal;
        final metric = switch (_signal) {
          _ProgressSignal.weight => Metric.weight,
          _ProgressSignal.waist => Metric.waist,
          _ProgressSignal.bodyFat => Metric.fat,
          _ => null,
        };
        final trend = metric == null
            ? null
            : MeasurementTrend.fromHistory(data.records, metric, start, end);
        final strength =
            data.strength
                .where((series) => series.exercise == _exercise)
                .firstOrNull ??
            data.strength.firstOrNull;
        return _Page(
          pageKey: 'progress',
          children: [
            const _Heading('Progress'),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final (days, label) in [
                  (14, '2 weeks'),
                  (30, 'Month'),
                  (0, 'All time'),
                ])
                  _Choice(
                    value: days,
                    label: label,
                    selected: _window == days,
                    onTap: (value) => setState(() => _window = value),
                  ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final (signal, label) in [
                  (_ProgressSignal.weight, 'Weight'),
                  (_ProgressSignal.waist, 'Waist'),
                  (_ProgressSignal.bodyFat, 'Body fat'),
                  (_ProgressSignal.strength, 'Strength'),
                  (_ProgressSignal.energy, 'Energy'),
                ])
                  _Choice(
                    value: signal,
                    label: label,
                    selected: _signal == signal,
                    onTap: (value) => setState(() => _signal = value),
                  ),
              ],
            ),
            if (trend != null && metric != null)
              _MeasurementTrendCard(trend: trend, metric: metric)
            else if (_signal == _ProgressSignal.strength)
              _ShoppingCard(
                children: [
                  const _Section('Heaviest load by date'),
                  if (strength == null)
                    const _Note(
                      'Log a set with a load in kg to start this view.',
                    )
                  else ...[
                    DropdownButton<Exercise>(
                      value: strength.exercise,
                      isExpanded: true,
                      items: [
                        for (final series in data.strength)
                          DropdownMenuItem(
                            value: series.exercise,
                            child: Text(series.exercise.label),
                          ),
                      ],
                      onChanged: (value) => setState(() => _exercise = value),
                    ),
                    _TrendChart(
                      raw: strength.points,
                      line: strength.points,
                      unit: 'kg',
                    ),
                    Text(
                      '${strength.points.length} dates with sets for this exercise.',
                    ),
                    for (final point in strength.points.reversed.take(4))
                      Text(
                        '${_date(point.day, format: 'd MMM y')} · ${amountText(point.value)} kg · ${point.detail}',
                      ),
                  ],
                ],
              )
            else
              _ShoppingCard(
                children: [
                  const _Section('Body check-ins'),
                  if (data.body.isEmpty)
                    const _Note('No body check-ins in this period.')
                  else ...[
                    Text(
                      '${data.body.length} dates recorded · ${data.body.where((item) => item.answer == CheckChoice.tired).length} marked tired',
                    ),
                    for (final item in data.body.take(7))
                      Text(
                        '${_date(item.day, format: 'd MMM y')} · ${item.answer.label}',
                      ),
                  ],
                ],
              ),
            _Stats([
              _Stat('Sets logged', '${data.movement.sets}'),
              _Stat('Walks saved', '${data.movement.walks}'),
              _Stat('Walking time', _elapsed(data.movement.walkTime)),
            ]),
            _Tile(
              title: goal.approvedAt == null
                  ? 'Goal awaiting confirmation'
                  : '${amountText(goal.primary)}% checkpoint',
              subtitle: [
                _date(goal.checkpoint, format: 'd MMM y'),
                if (goal.stretch case final stretch?)
                  '${amountText(stretch)}% stretch',
              ].join(' · '),
              icon: Icons.flag_outlined,
              onTap: () => _push(
                context,
                _ProfileEditor(profile: data.profile),
                '/settings/profile',
              ),
            ),
            _Tile(
              title: 'Review my week',
              subtitle: 'Training, walks and diary coverage',
              icon: Icons.calendar_view_week_outlined,
              onTap: () =>
                  _push(context, const _WeeklyScreen(), '/progress/weekly'),
            ),
            _Tile(
              title: 'Body measurements',
              subtitle: 'Dated readings and progress photos',
              icon: Icons.straighten,
              onTap: () => _push(
                context,
                const _MeasurementsScreen(),
                '/progress/measurements',
              ),
            ),
            FilledButton(
              onPressed: () => _push(
                context,
                const _MeasurementEditor(),
                '/progress/measurements/new',
              ),
              child: const Text('Add measurements'),
            ),
          ],
        );
      },
    );
  }
}

class _MeasurementTrendCard extends StatelessWidget {
  const _MeasurementTrendCard({required this.trend, required this.metric});
  final MeasurementTrend trend;
  final Metric metric;

  @override
  Widget build(BuildContext context) {
    final points = [
      for (final record in trend.observations)
        TrendPoint(record.day, record.value, record.source),
    ];
    return _ShoppingCard(
      children: [
        _Section(metric.label),
        if (points.isEmpty)
          const _Note('No readings in this period.')
        else ...[
          _TrendChart(raw: points, line: trend.series, unit: metric.unit),
          if (metric == Metric.weight)
            _Note(
              trend.series.isEmpty
                  ? '${points.length} weigh-in dates shown. A 7-day trend needs at least three readings on different days.'
                  : '${points.length} weigh-in dates shown. Circles are readings. The line is the 7-day average where coverage allows it.',
            ),
          for (final record in trend.observations.reversed.take(4))
            Text(
              '${_date(record.day, format: 'd MMM y')} · ${record.display} · ${record.source}',
            ),
        ],
      ],
    );
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({
    required this.raw,
    required this.line,
    required this.unit,
  });
  final List<TrendPoint> raw, line;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final points = [...raw, ...line];
    final low = points
        .map((point) => point.value)
        .reduce((a, b) => a < b ? a : b);
    final high = points
        .map((point) => point.value)
        .reduce((a, b) => a > b ? a : b);
    final first = raw.first.day;
    final last = raw.last.day;
    return Semantics(
      image: true,
      label:
          '${raw.length} recorded dates from ${_date(first)} to ${_date(last)}. Values from ${amountText(low)} to ${amountText(high)} $unit.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${amountText(high)} $unit',
            style: const TextStyle(color: _muted),
          ),
          SizedBox(
            height: 112,
            child: CustomPaint(painter: _TrendPainter(raw, line, low, high)),
          ),
          if (low != high)
            Text(
              '${amountText(low)} $unit',
              style: const TextStyle(color: _muted),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_date(first, format: 'd MMM')),
              if (last != first) Text(_date(last, format: 'd MMM')),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.raw, this.line, this.low, this.high);
  final List<TrendPoint> raw, line;
  final double low, high;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 7.0;
    final left = BerlinClock.parseDay(raw.first.day);
    final span = BerlinClock.parseDay(raw.last.day).difference(left).inDays;
    Offset locate(TrendPoint point) {
      final x = span == 0
          ? .5
          : BerlinClock.parseDay(point.day).difference(left).inDays / span;
      final y = high == low ? .5 : (high - point.value) / (high - low);
      return Offset(
        pad + x * (size.width - 2 * pad),
        pad + y * (size.height - 2 * pad),
      );
    }

    final grid = Paint()..color = _border;
    for (var i = 0; i < 3; i++) {
      final y = pad + (size.height - 2 * pad) * i / 2;
      canvas.drawLine(Offset(pad, y), Offset(size.width - pad, y), grid);
    }
    if (line.isNotEmpty) {
      final initial = locate(line.first);
      final path = Path()..moveTo(initial.dx, initial.dy);
      for (final point in line.skip(1)) {
        final next = locate(point);
        path.lineTo(next.dx, next.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = _forest
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      for (final point in line) {
        canvas.drawCircle(locate(point), 3, Paint()..color = _forest);
      }
    }
    for (final point in raw) {
      canvas.drawCircle(
        locate(point),
        3.5,
        Paint()
          ..color = _green
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }
  }

  @override
  bool shouldRepaint(_TrendPainter previous) =>
      previous.raw != raw ||
      previous.line != line ||
      previous.low != low ||
      previous.high != high;
}

class _MeasurementsScreen extends StatelessWidget {
  const _MeasurementsScreen();

  @override
  Widget build(BuildContext context) => _Data<List<Measurement>>(
    query: 'measurements history',
    load: (store) => store.measurements(),
    builder: (context, records) => _Page(
      children: [
        const _Heading('Body measurements', kicker: 'Progress', back: true),
        FilledButton(
          onPressed: () => _push(
            context,
            const _MeasurementEditor(),
            '/progress/measurements/new',
          ),
          child: const Text('Add measurements'),
        ),
        _Tile(
          title: 'Progress photos',
          subtitle: 'Private, dated photos',
          icon: Icons.photo_outlined,
          onTap: () =>
              _push(context, const _ProgressPhotosScreen(), '/progress/photos'),
        ),
        const _Section('History'),
        if (records.isEmpty)
          const _Note('Add a reading to start your history.'),
        for (final record in records)
          _Tile(
            title: '${record.metric.label} · ${record.display}',
            subtitle:
                '${_date(record.day, format: 'd MMM y')} · ${record.source}',
            icon: Icons.straighten,
            onTap: () => _push(
              context,
              _MeasurementCorrection(record),
              '/progress/measurements/edit',
            ),
          ),
      ],
    ),
  );
}

class _MeasurementCorrection extends StatefulWidget {
  const _MeasurementCorrection(this.record);
  final Measurement record;
  @override
  State<_MeasurementCorrection> createState() => _MeasurementCorrectionState();
}

class _MeasurementCorrectionState extends State<_MeasurementCorrection> {
  late final _value = TextEditingController(
    text: amountText(widget.record.value),
  );
  late String _day = widget.record.day;
  bool _working = false;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_working) return;
    final value = parseDecimal(_value.text);
    if (!remove && value == null) {
      _notice(context, 'Enter a valid measurement.');
      return;
    }
    final store = _AppScope.read(context);
    setState(() => _working = true);
    try {
      if (remove) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Remove this reading?'),
            content: const Text(
              'The reading will be excluded from your measurements and charts.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove reading'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      final result = await _attempt(
        context,
        () => remove
            ? store.removeMeasurement(store.newId(), widget.record)
            : store.correctMeasurement(
                store.newId(),
                widget.record,
                value!,
                day: _day,
              ),
      );
      if (mounted && result != null) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    return _Page(
      children: [
        _Heading(
          record.metric.label,
          kicker: 'Measurement history',
          back: true,
        ),
        _Note(
          '${_date(record.day, format: 'd MMM y')} · ${record.display} · ${record.source}',
        ),
        if (record.correctionOf case final previous?)
          _Data(
            query: ('source measurement', previous),
            load: (store) async =>
                (record: await store.originalMeasurement(previous)),
            builder: (context, source) => source.record == null
                ? const SizedBox.shrink()
                : _Tile(
                    title: 'Previous reading',
                    subtitle:
                        '${source.record!.display} · ${source.record!.source}',
                    icon: Icons.history,
                  ),
          ),
        _Tile(
          title: 'Measurement date',
          subtitle: _date(_day, format: 'd MMM y'),
          icon: Icons.event_outlined,
          onTap: _working
              ? null
              : () async {
                  final selected = await _chooseDate(context, _day);
                  if (mounted && selected != null) {
                    setState(() => _day = selected);
                  }
                },
        ),
        _decimalField(_value, record.metric.label, unit: record.metric.unit),
        FilledButton(
          onPressed: _working ? null : _save,
          child: const Text('Save correction'),
        ),
        OutlinedButton(
          onPressed: _working ? null : () => _save(remove: true),
          child: const Text('Remove reading'),
        ),
      ],
    );
  }
}

class _ProgressPhotosScreen extends StatefulWidget {
  const _ProgressPhotosScreen();
  @override
  State<_ProgressPhotosScreen> createState() => _ProgressPhotosScreenState();
}

class _ProgressPhotosScreenState extends State<_ProgressPhotosScreen> {
  bool _working = false;
  String? _day;

  Future<void> _add() async {
    if (_working) return;
    final store = _AppScope.read(context);
    final device = _AppScope.device(context);
    final day = _day ?? store.clock.today;
    setState(() => _working = true);
    try {
      await _attempt(context, () async {
        final file = await device.gallery();
        if (file != null && mounted) {
          await store.addProgressPhoto(store.newId(), day, file);
        }
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Data<List<ProgressPhoto>>(
    query: 'progress photos',
    load: (store) => store.progressPhotos(),
    builder: (context, photos) {
      final store = _AppScope.read(context);
      final day = _day ?? store.clock.today;
      return _Page(
        children: [
          const _Heading('Progress photos', back: true),
          _Tile(
            title: 'Photo date',
            subtitle: _date(day, format: 'd MMM y'),
            icon: Icons.event_outlined,
            onTap: _working
                ? null
                : () async {
                    final selected = await _chooseDate(context, day);
                    if (mounted && selected != null) {
                      setState(() => _day = selected);
                    }
                  },
          ),
          FilledButton(
            onPressed: _working ? null : _add,
            child: const Text('Choose private photo'),
          ),
          for (final photo in photos)
            _Tile(
              title: _date(photo.day, format: 'd MMM y'),
              subtitle: 'On this device',
              icon: Icons.photo_outlined,
              onTap: () => _push(
                context,
                _ProgressPhotoScreen(photo),
                '/progress/photos/${photo.id}',
              ),
            ),
        ],
      );
    },
  );
}

class _ProgressPhotoScreen extends StatelessWidget {
  const _ProgressPhotoScreen(this.photo);
  final ProgressPhoto photo;
  @override
  Widget build(BuildContext context) {
    final store = _AppScope.read(context);
    final file = store.mediaFile(photo.mediaKey);
    return _Page(
      children: [
        _Heading('Progress photo', kicker: _date(photo.day), back: true),
        if (file == null)
          const _Note('This photo is unavailable.')
        else
          Image.file(
            file,
            fit: BoxFit.contain,
            cacheWidth: 1100,
            semanticLabel: 'Progress photo from ${_date(photo.day)}',
            errorBuilder: (_, _, _) =>
                const _Note('This photo is unavailable.'),
          ),
        OutlinedButton(
          onPressed: () async {
            final approved = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove progress photo?'),
                content: const Text('This removes the diary’s private copy.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Remove photo'),
                  ),
                ],
              ),
            );
            if (!context.mounted || approved != true) return;
            final saved = await _attempt(context, () async {
              await store.removeProgressPhoto(photo);
              return true;
            });
            if (context.mounted && saved == true) Navigator.pop(context);
          },
          child: const Text('Remove photo'),
        ),
      ],
    );
  }
}
