import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_controller.dart';
import 'map/map_engine.dart';
import 'map/map_styles.dart';
import 'screens/map_screen.dart';
import 'theme/app_theme.dart';
import 'utils/layout.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Phones stay upright (held, or mounted upright in the car). Tablets turn
  // any way: the screens adapt to the window (see Layout).
  if (!Layout.isTablet(_screenSize())) {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  // Google's map or ours (car screens without Google Play services).
  await MapEngine.check();
  final app = AppController();
  runApp(SpeedAlertApp(app: app));
  app.init();
}

/// The device's whole screen in logical pixels (not the app's window, which
/// can be narrow in iPad split view).
Size _screenSize() {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final display = view.display;
  return display.size.isEmpty
      ? view.physicalSize / view.devicePixelRatio
      : display.size / display.devicePixelRatio;
}

class SpeedAlertApp extends StatefulWidget {
  const SpeedAlertApp({super.key, required this.app});

  final AppController app;

  @override
  State<SpeedAlertApp> createState() => _SpeedAlertAppState();
}

class _SpeedAlertAppState extends State<SpeedAlertApp> {
  // Light / dark / follow the phone, from the Appearance setting.
  late final ValueNotifier<ThemeMode> _mode = ValueNotifier(_current());

  // Built once so the whole app isn't rebuilt on every GPS update.
  late final Widget _home = MapScreen(app: widget.app);

  ThemeMode _current() => themeModeFor(widget.app.settings.mapLook);

  void _sync() => _mode.value = _current();

  @override
  void initState() {
    super.initState();
    widget.app.addListener(_sync);
  }

  @override
  void dispose() {
    widget.app.removeListener(_sync);
    _mode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _mode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Abdullah BYD',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: buildAppTheme(Brightness.light),
        darkTheme: buildAppTheme(Brightness.dark),
        home: _home,
        // Very large system text would overflow the fixed-size driving
        // panels; above 1.3x the app stays at 1.3x.
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: child!,
        ),
      ),
    );
  }
}
