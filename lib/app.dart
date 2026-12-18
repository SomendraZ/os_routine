import 'theme/calendar_config.dart';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data/repository.dart';
import 'data/roadmap_repository.dart';
import 'features/auth.dart';
import 'features/dashboard.dart';
import 'services/reminders.dart';
import 'state/routine_store.dart';
import 'state/application_sync.dart';
import 'state/roadmap_store.dart';

import 'theme/routine_theme.dart';
import 'theme/brand.dart';

class RoutineApp extends StatefulWidget {
  const RoutineApp({
    super.key,
    required this.storage,
    this.client,
    this.clock,
    this.autoRefresh = true,
    this.startupError,
  });
  final SharedPreferencesAsync storage;
  final SupabaseClient? client;
  final DateTime Function()? clock;
  final bool autoRefresh;
  final String? startupError;

  @override
  State<RoutineApp> createState() => _RoutineAppState();
}

class _RoutineAppState extends State<RoutineApp> with WidgetsBindingObserver {
  RoutineStore? _store;
  RoadmapStore? _roadmaps;
  Timer? _roadmapTimer;
  User? _user;
  StreamSubscription<AuthState>? _subscription;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  Timer? _reminderTimer;
  late final Reminders _reminders;
  bool _recover = false;
  var _destination = DashboardDestination.home;
  var _navigator = GlobalKey<NavigatorState>();
  String? _reminderKey;
  static const _themePreference = 'routine_os.auth_dark_mode';
  bool? _signedOutDark;

  Future<void> _restoreSignedOutTheme() async {
    try {
      final dark = await widget.storage.getBool(_themePreference);
      if (mounted && _signedOutDark == null && dark != null) {
        setState(() => _signedOutDark = dark);
      }
    } catch (_) {
      // The system theme is the fallback when storage is unavailable.
    }
  }

  Future<void> _setTheme(bool dark) async {
    final store = _store;
    setState(() => _signedOutDark = dark);
    await Future.wait([
      if (store != null) store.setDarkMode(dark),
      widget.storage.setBool(_themePreference, dark),
    ]);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_restoreSignedOutTheme());
    WidgetsBinding.instance.addObserver(this);
    _reminders = Reminders(() {
      if (mounted) {
        _navigator.currentState?.popUntil((route) => route.isFirst);
        setState(() => _destination = DashboardDestination.home);
      }
    });
    _user = widget.client?.auth.currentUser;
    if (widget.startupError == null) _switchAccount(_user);
    unawaited(_reminders.reconcile(_store));
    _subscription = widget.client?.auth.onAuthStateChange.listen((event) {
      if (!mounted) return;
      setState(() {
        if (event.event == AuthChangeEvent.passwordRecovery) {
          _recover = true;
          _navigator = GlobalKey<NavigatorState>();
        }
        if (event.session == null) _recover = false;
        _switchAccount(event.session?.user);
      });
    }, onError: (Object _) {});
    if (widget.autoRefresh && Reminders.android) {
      _reminderTimer = Timer.periodic(
        const Duration(minutes: 2),
        (_) => unawaited(_reminders.reconcile(_store)),
      );
    }
    if (widget.autoRefresh && widget.client != null) {
      _roadmapTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_roadmaps?.refresh()),
      );
      _connectivity = Connectivity().onConnectivityChanged.listen((status) {
        if (status.any((item) => item != ConnectivityResult.none)) {
          unawaited(_refreshAccount());
        }
      }, onError: (Object _) {});
    }
  }

  void _switchAccount(User? user) {
    _user = user;
    final owner = widget.client == null ? 'demo' : user?.id;
    if (_store?.repository.owner == owner) return;
    _store?.removeListener(_onStoreChange);
    _store?.dispose();
    _store = null;
    _roadmaps?.dispose();
    _roadmaps = null;
    _reminderKey = null;
    _destination = DashboardDestination.home;
    _navigator = GlobalKey<NavigatorState>();
    if (owner == null) {
      unawaited(_reminders.reconcile(null));
      return;
    }
    final store = RoutineStore(
      RoutineRepository(widget.storage, widget.client, owner),
      clock: widget.clock,
      autoRefresh: widget.autoRefresh,
    );
    _store = store;
    final roadmaps = RoadmapStore(RoadmapRepository(store.repository));
    _roadmaps = roadmaps;
    unawaited(roadmaps.start());
    store.addListener(_onStoreChange);
    unawaited(store.start());
  }

  void _onStoreChange() {
    final store = _store;
    if (!mounted || store == null) return;
    if (!Reminders.android || store.loading) return;
    final key = reminderPlanKey(store);
    if (key != _reminderKey) {
      _reminderKey = key;
      unawaited(_reminders.reconcile(store));
    }
  }

  Future<void> _refreshAccount() async {
    final store = _store;
    final roadmaps = _roadmaps;
    if (store != null && roadmaps != null) {
      await ApplicationSync(store, roadmaps).refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _store?.tick();
      unawaited(_refreshAccount());
      unawaited(_reminders.reconcile(_store));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reminderTimer?.cancel();
    _roadmapTimer?.cancel();
    _roadmaps?.dispose();
    unawaited(_subscription?.cancel());
    unawaited(_connectivity?.cancel());
    _store?.dispose();
    _reminders.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store == null) return _material(null, false);
    return ChangeNotifierProvider.value(
      value: store,
      child: Selector<RoutineStore, bool>(
        selector: (_, store) => store.light,
        builder: (_, light, _) => _material(store, light),
      ),
    );
  }

  Widget _material(RoutineStore? store, bool light) {
    return Provider<Future<void> Function(bool)>.value(
      value: _setTheme,
      child: MaterialApp(
        navigatorKey: _navigator,
        title: 'RoutineOS',
        localizationsDelegates: const [calendarLocalizations],
        debugShowCheckedModeBanner: false,
        theme: routineTheme(Brightness.light),
        darkTheme: routineTheme(Brightness.dark),
        themeMode: store == null
            ? switch (_signedOutDark) {
                true => ThemeMode.dark,
                false => ThemeMode.light,
                null => ThemeMode.system,
              }
            : light
            ? ThemeMode.light
            : ThemeMode.dark,
        home: widget.startupError != null
            ? Scaffold(
                appBar: AppBar(
                  title: const BrandWordmark(),
                  actions: const [ThemeToggle()],
                ),
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xl),
                    child: Text(
                      widget.startupError!,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            : store == null || _recover
            ? AuthScreen(
                auth: widget.client!.auth,
                recovery: _recover,
                onRecovered: () => setState(() => _recover = false),
              )
            : MultiProvider(
                key: ValueKey(store.repository.owner),
                providers: [
                  ChangeNotifierProvider.value(value: store),
                  ChangeNotifierProvider.value(value: _reminders),
                  ChangeNotifierProvider.value(value: _roadmaps!),
                ],
                child: Dashboard(
                  user: _user,
                  auth: widget.client?.auth,
                  selected: _destination,
                  onSelect: (value) => setState(() => _destination = value),
                ),
              ),
      ),
    );
  }
}
