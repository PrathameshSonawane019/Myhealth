part of 'app.dart';

const _cream = Color(0xFFF5F8F2);
const _ink = Color(0xFF172A21);
const _muted = Color(0xFF4E6258);
const _forest = Color(0xFF153A2C);
const _green = Color(0xFF205640);
const _leaf = Color(0xFFDCEDE0);
const _fog = Color(0xFFEAF0E8);
const _border = Color(0xFFD0DCD0);
const _clay = Color(0xFFA44324);
const _clayTint = Color(0xFFF9E8DE);
const _white = Color(0xFFFFFFFF);

ThemeData _theme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: _green,
    primary: _green,
    onPrimary: _white,
    surface: _cream,
    onSurface: _ink,
    onSurfaceVariant: _muted,
    outline: _border,
    error: _clay,
    secondaryContainer: _leaf,
    onSecondaryContainer: _green,
  ),
  scaffoldBackgroundColor: _cream,
  textTheme: const TextTheme(
    bodyMedium: TextStyle(fontSize: 14, height: 1.35, color: _ink),
    bodyLarge: TextStyle(fontSize: 16, height: 1.35, color: _ink),
    titleMedium: TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      color: _ink,
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: _green,
      minimumSize: const Size(48, 50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      backgroundColor: _white,
      foregroundColor: _green,
      minimumSize: const Size(48, 50),
      side: const BorderSide(color: _border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700),
    ),
  ),
  navigationBarTheme: NavigationBarThemeData(
    height: 68,
    backgroundColor: _cream,
    indicatorColor: _leaf,
    labelTextStyle: WidgetStateProperty.resolveWith(
      (states) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: states.contains(WidgetState.selected) ? _green : _muted,
      ),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: _white,
    isDense: false,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(13),
      borderSide: const BorderSide(color: _border),
    ),
  ),
  bottomSheetTheme: const BottomSheetThemeData(
    backgroundColor: _cream,
    showDragHandle: true,
  ),
  dividerColor: _border,
);

class _Page extends StatelessWidget {
  const _Page({required this.children, this.pageKey});
  final List<Widget> children;
  final String? pageKey;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 576),
        child: ListView(
          key: pageKey == null ? null : PageStorageKey(pageKey),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
          children: _spaced(children),
        ),
      ),
    ),
  );
}

List<Widget> _spaced(List<Widget> children, [double spacing = 10]) => [
  for (var index = 0; index < children.length; index++) ...[
    if (index != 0) SizedBox(height: spacing),
    children[index],
  ],
];

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.kicker, this.back = false, this.action});
  final String title;
  final String? kicker;
  final bool back;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (kicker != null) ...[
              Text(
                kicker!,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _muted,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Semantics(header: true, child: Text(title, style: _serif(32))),
          ],
        ),
      ),
      if (back || action != null) ...[
        const SizedBox(width: 8),
        action ??
            _SquareButton(
              icon: Icons.chevron_left,
              label: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
      ],
    ],
  );
}

TextStyle _serif(double size, [Color color = _ink]) =>
    TextStyle(fontFamily: 'serif', fontSize: size, height: 1.16, color: color);

class _SquareButton extends StatelessWidget {
  const _SquareButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => IconButton.filled(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon),
    style: IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: _fog,
      foregroundColor: _green,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    this.subtitle,
    this.icon,
    this.onTap,
    this.trailing,
    this.attention = false,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final color = attention ? _clay : _green;
    return Material(
      color: _white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: const BorderSide(color: _border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: onTap == null ? 0 : 48),
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: attention ? _clayTint : _fog,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: const TextStyle(color: _muted, fontSize: 13),
                      ),
                  ],
                ),
              ),
              if (trailing case final widget?)
                widget
              else if (onTap != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, color: color, size: 21),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.attention = false});
  final String text;
  final bool attention;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: attention ? _clayTint : _leaf,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Text(text, style: TextStyle(color: attention ? _clay : _forest)),
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.label,
    required this.title,
    required this.detail,
    required this.actions,
    this.attention = false,
  });
  final String label, title, detail;
  final List<Widget> actions;
  final bool attention;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: attention ? _clay : _forest,
      borderRadius: BorderRadius.circular(19),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _spaced([
          Text(
            label,
            style: TextStyle(
              color: attention ? _clayTint : _leaf,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          Semantics(
            header: true,
            child: Text(title, style: _serif(30, _white)),
          ),
          Text(detail, style: const TextStyle(color: _white)),
          const SizedBox(height: 1),
          if (actions.length == 1)
            SizedBox(width: double.infinity, child: actions.single)
          else
            _ButtonRow(actions),
        ], 5),
      ),
    ),
  );
}

ButtonStyle _onHero() =>
    FilledButton.styleFrom(backgroundColor: _white, foregroundColor: _forest);
ButtonStyle _heroOutline() => OutlinedButton.styleFrom(
  backgroundColor: Colors.transparent,
  foregroundColor: _white,
  side: const BorderSide(color: Color(0xFF85A194)),
);

class _ButtonRow extends StatelessWidget {
  const _ButtonRow(this.buttons);
  final List<Widget> buttons;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 285 ||
          MediaQuery.textScalerOf(context).scale(14) > 19) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _spaced(buttons, 8),
        );
      }
      return Row(
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: buttons[i]),
          ],
        ],
      );
    },
  );
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.onTap, this.accent = false});
  final String label, value;
  final VoidCallback? onTap;
  final bool accent;
  @override
  Widget build(BuildContext context) => Material(
    color: accent ? _leaf : _fog,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 66),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
              const SizedBox(height: 3),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Stats extends StatelessWidget {
  const _Stats(this.children);
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final large = MediaQuery.textScalerOf(context).scale(14) > 18;
      final columns = large || constraints.maxWidth < 310 ? 2 : children.length;
      final width = (constraints.maxWidth - (columns - 1) * 7) / columns;
      return Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.value,
    required this.label,
    required this.selected,
    required this.onTap,
    this.attention = false,
  });
  final T value;
  final String label;
  final bool selected, attention;
  final ValueChanged<T>? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 1),
    child: Semantics(
      selected: selected,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          backgroundColor: attention
              ? _clayTint
              : selected
              ? _leaf
              : _white,
          foregroundColor: attention ? _clay : _green,
          side: BorderSide(
            color: selected ? (attention ? _clay : _green) : _border,
          ),
        ),
        onPressed: onTap == null ? null : () => onTap!(value),
        child: Text(label),
      ),
    ),
  );
}

class _Data<T> extends StatefulWidget {
  const _Data({required this.query, required this.load, required this.builder});
  final Object query;
  final Future<T> Function(LocalStore) load;
  final Widget Function(BuildContext, T) builder;
  @override
  State<_Data<T>> createState() => _DataState<T>();
}

class _DataState<T> extends State<_Data<T>> {
  Future<T>? _future;
  Object? _key;
  @override
  Widget build(BuildContext context) {
    final store = _AppScope.watch(context);
    final key = (widget.query, store, store.revision);
    if (key != _key) {
      _key = key;
      _future = widget.load(store);
    }
    return FutureBuilder<T>(
      key: ValueKey(widget.query),
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _Page(
            children: [
              const _Note(
                'The local record could not be loaded.',
                attention: true,
              ),
              OutlinedButton(
                onPressed: () => setState(() => _key = null),
                child: const Text('Try again'),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return widget.builder(context, snapshot.requireData);
      },
    );
  }
}

Future<T?> _attempt<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  try {
    return await action();
  } on RuleViolation catch (error) {
    if (context.mounted) _notice(context, error.message);
  } on AiFailure catch (error) {
    if (context.mounted) _notice(context, error.message);
  } on AudioFailure catch (error) {
    if (context.mounted) _notice(context, error.message);
  } catch (_) {
    if (context.mounted) {
      _notice(context, 'The local change could not be saved. Try again.');
    }
  }
  return null;
}

void _notice(BuildContext context, String message, {VoidCallback? undo}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: undo == null
            ? null
            : SnackBarAction(label: 'Undo', onPressed: undo),
      ),
    );
}

String _date(String day, {String format = 'EEE, d MMMM'}) =>
    DateFormat(format).format(BerlinClock.parseDay(day));
String _time(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
TimeOfDay _timeOfDay(int minute) =>
    TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

Future<String?> _chooseDate(
  BuildContext context,
  String current, {
  String? last,
}) async {
  final clock = _AppScope.read(context).clock;
  final end = BerlinClock.parseDay(last ?? clock.today);
  final selected = BerlinClock.parseDay(current);
  final first = DateTime(1900);
  final date = await showDatePicker(
    context: context,
    initialDate: selected.isAfter(end) ? end : selected,
    firstDate: first,
    lastDate: end,
    currentDate: BerlinClock.parseDay(clock.today),
  );
  return date == null ? null : BerlinClock.civilDay(date);
}

Future<int?> _chooseTime(BuildContext context, int initial) async {
  final selected = await showTimePicker(
    context: context,
    initialTime: _timeOfDay(initial),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
      child: child!,
    ),
  );
  return selected == null ? null : selected.hour * 60 + selected.minute;
}

Future<T?> _sheetChoice<T>(
  BuildContext context,
  String title,
  Iterable<T> options,
  String Function(T) label,
) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .75,
    ),
    child: _Page(
      children: [
        _Heading(title),
        for (final option in options)
          _Tile(
            title: label(option),
            onTap: () => Navigator.pop(context, option),
          ),
      ],
    ),
  ),
);
