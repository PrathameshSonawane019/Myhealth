import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../ai_contracts.dart';
import '../ai_gateway.dart';
import '../ai_service.dart';
import '../audio.dart';
import '../capture.dart';
import '../coach_models.dart';
import '../domain.dart';
import '../food.dart';
import '../food_device.dart';
import '../fixture_gateway.dart';
import '../meal_catalog.dart';
import '../progress.dart';
import '../recipes.dart';
import '../shopping.dart';
import '../steps.dart';
import '../steps_sync.dart';
import '../store.dart';
import '../training.dart';
import '../voice_device.dart';

part 'capture_screen.dart';
part 'audio_screen.dart';
part 'coach_screen.dart';
part 'components.dart';
part 'diary_screen.dart';
part 'food_extraction_screen.dart';
part 'gateway_screen.dart';
part 'grocery_screen.dart';
part 'hydration_screen.dart';
part 'meal_suggestions_screen.dart';
part 'plan_screen.dart';
part 'progress_screen.dart';
part 'saved_food_screen.dart';
part 'setup_screen.dart';
part 'steps_screen.dart';
part 'symptom_screen.dart';
part 'today_screen.dart';
part 'training_screen.dart';
part 'walk_screen.dart';
part 'workout_screen.dart';
part 'weekly_screen.dart';

class TransformationApp extends StatefulWidget {
  const TransformationApp({
    super.key,
    required this.openStore,
    this.foodDevice = const AndroidFoodDevice(),
    this.voiceDevice = const AndroidVoice(),
    this.audioDevice = const AndroidAudio(),
    this.stepsDevice,
    this.aiGateway,
  });
  final Future<LocalStore> Function() openStore;
  final FoodDevice foodDevice;
  final VoiceDevice voiceDevice;
  final AudioDevice audioDevice;
  final StepsDevice? stepsDevice;
  final AiGateway? aiGateway;

  @override
  State<TransformationApp> createState() => _TransformationAppState();
}

class _TransformationAppState extends State<TransformationApp> {
  late Future<LocalStore> _opened = widget.openStore();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Transformation',
    debugShowCheckedModeBanner: false,
    theme: _theme(),
    home: FutureBuilder<LocalStore>(
      future: _opened,
      builder: (context, snapshot) => switch (snapshot) {
        AsyncSnapshot(:final data?) => _DiarySession(
          store: data,
          foodDevice: widget.foodDevice,
          voiceDevice: widget.voiceDevice,
          audioDevice: widget.audioDevice,
          stepsDevice:
              widget.stepsDevice ??
              (data.mode == StoreMode.personal ? const AndroidSteps() : null),
          gateway:
              widget.aiGateway ??
              (data.mode == StoreMode.fixtures
                  ? const FixtureGateway()
                  : const PrivateGateway()),
        ),
        AsyncSnapshot(hasError: true) => Scaffold(
          body: _Page(
            children: [
              const _Heading('Open your diary'),
              const _Note('The local diary could not be opened.'),
              FilledButton(
                onPressed: () => setState(() => _opened = widget.openStore()),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
        _ => const Scaffold(body: Center(child: CircularProgressIndicator())),
      },
    ),
  );
}

class _DiarySession extends StatefulWidget {
  const _DiarySession({
    required this.store,
    required this.foodDevice,
    required this.voiceDevice,
    required this.audioDevice,
    required this.stepsDevice,
    required this.gateway,
  });
  final LocalStore store;
  final FoodDevice foodDevice;
  final VoiceDevice voiceDevice;
  final AudioDevice audioDevice;
  final StepsDevice? stepsDevice;
  final AiGateway gateway;

  @override
  State<_DiarySession> createState() => _DiarySessionState();
}

class _DiarySessionState extends State<_DiarySession>
    with WidgetsBindingObserver {
  final _clockSignal = ValueNotifier(0);
  late final _steps = StepsSync(widget.store, widget.stepsDevice);
  late final Listenable _updates = Listenable.merge([
    widget.store,
    _clockSignal,
  ]);
  Timer? _timer;
  bool _inForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _inForeground =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _schedule();
    if (_inForeground) unawaited(_steps.refresh());
    unawaited(_updateReminder(widget.store));
    unawaited(_recoverFoodGallery(widget.store, widget.foodDevice));
  }

  void _schedule() {
    _timer?.cancel();
    final millis = widget.store.clock.now.millisecondsSinceEpoch;
    _timer = Timer(Duration(milliseconds: 60000 - millis % 60000), () {
      _clockSignal.value++;
      if (_inForeground) _steps.refreshIfDue();
      _schedule();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inForeground = state == AppLifecycleState.resumed;
    if (_inForeground) {
      _clockSignal.value++;
      _schedule();
      unawaited(_steps.refresh());
      unawaited(_updateReminder(widget.store));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _clockSignal.dispose();
    _steps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AppScope(
    widget.store,
    widget.foodDevice,
    widget.voiceDevice,
    widget.audioDevice,
    _steps,
    widget.gateway,
    _updates,
    child: _Data<Profile>(
      query: 'launch',
      load: (store) => store.profile(),
      builder: (context, profile) => profile.setupComplete || profile.deferred
          ? const _Shell()
          : Scaffold(
              body: _SetupScreen(
                step: profile.step,
                profile: profile,
                initial: true,
              ),
            ),
    ),
  );
}

class _AppScope extends InheritedNotifier<Listenable> {
  const _AppScope(
    this.store,
    this.foodDevice,
    this.voiceDevice,
    this.audioDevice,
    this.stepsSync,
    this.gateway,
    Listenable updates, {
    required super.child,
  }) : super(notifier: updates);

  final LocalStore store;
  final FoodDevice foodDevice;
  final VoiceDevice voiceDevice;
  final AudioDevice audioDevice;
  final StepsSync stepsSync;
  final AiGateway gateway;
  static LocalStore watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppScope>()!.store;
  static LocalStore read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScope>()!.store;
  static FoodDevice device(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScope>()!.foodDevice;
  static VoiceDevice voice(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScope>()!.voiceDevice;
  static AudioDevice audio(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScope>()!.audioDevice;
  static StepsSync steps(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_AppScope>()!.stepsSync;
  static AiService ai(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_AppScope>()!;
    return AiService(scope.store, scope.gateway);
  }
}

class _Shell extends StatefulWidget {
  const _Shell();
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _index = 0;
  final _keys = List.generate(5, (index) => GlobalKey<NavigatorState>());
  static const _destinations = [
    NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Today'),
    NavigationDestination(icon: Icon(Icons.restaurant_outlined), label: 'Food'),
    NavigationDestination(icon: Icon(Icons.fitness_center), label: 'Train'),
    NavigationDestination(icon: Icon(Icons.show_chart), label: 'Progress'),
    NavigationDestination(
      icon: Icon(Icons.chat_bubble_outline),
      label: 'Coach',
    ),
  ];
  static const _pages = [
    _TodayScreen(),
    _DiaryScreen(),
    _TrainScreen(),
    _ProgressScreen(),
    _CoachScreen(),
  ];

  Future<T?> open<T>(int tab, Widget page, String route) {
    if (tab != _index) setState(() => _index = tab);
    return _keys[tab].currentState!.push<T>(
      MaterialPageRoute(
        builder: (_) => page,
        settings: RouteSettings(name: route),
      ),
    );
  }

  void select(int index) {
    if (index == _index) {
      _keys[index].currentState?.popUntil((route) => route.isFirst);
    } else {
      setState(() => _index = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fixtures = _AppScope.read(context).mode == StoreMode.fixtures;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Column(
          children: [
            if (fixtures) const SafeArea(bottom: false, child: _FixtureLabel()),
            Expanded(
              child: _Tabs(
                shell: this,
                index: _index,
                child: IndexedStack(
                  index: _index,
                  children: [
                    for (var index = 0; index < _pages.length; index++)
                      NavigatorPopHandler<Object?>(
                        enabled: index == _index,
                        onPopWithResult: (result) =>
                            _keys[index].currentState!.pop(result),
                        child: Navigator(
                          key: _keys[index],
                          onGenerateRoute: (settings) =>
                              MaterialPageRoute<void>(
                                builder: (_) => _pages[index],
                                settings: settings,
                              ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: select,
        destinations: _destinations,
      ),
    );
  }
}

class _Tabs extends InheritedWidget {
  const _Tabs({required this.shell, required this.index, required super.child});
  final _ShellState shell;
  final int index;
  static _ShellState of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Tabs>()!.shell;
  static int watchIndex(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Tabs>()?.index ?? 1;
  static int routeIndex(BuildContext context) {
    final tabs = context.getInheritedWidgetOfExactType<_Tabs>();
    final navigator = Navigator.maybeOf(context);
    final index =
        tabs?.shell._keys.indexWhere((key) => key.currentState == navigator) ??
        -1;
    return index < 0 ? tabs?.index ?? 1 : index;
  }

  @override
  bool updateShouldNotify(_Tabs oldWidget) => index != oldWidget.index;
}

class _FixtureLabel extends StatelessWidget {
  const _FixtureLabel();
  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: _clayTint,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Center(
        child: Text(
          'Development fixture profile',
          style: TextStyle(color: _clay, fontWeight: FontWeight.w700),
        ),
      ),
    ),
  );
}

Future<T?> _push<T>(BuildContext context, Widget page, String route) =>
    Navigator.of(context).push<T>(
      MaterialPageRoute(
        builder: (_) => page,
        settings: RouteSettings(name: route),
      ),
    );
