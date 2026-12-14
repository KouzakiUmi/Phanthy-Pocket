import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'appearance.dart';
import 'follow_latest.dart';
import 'engine.dart';
import 'model_order.dart';
import 'folder_picker.dart';
import 'message_tile.dart';
import 'terminal_page.dart';
import 'cli_page.dart';
part 'settings.dart';
part 'workspace.dart';
part 'session_host.dart';
part 'notices.dart';
part 'usage.dart';
part 'session_panel.dart';
part 'settings_workspace.dart';
part 'chat.dart';
part 'selection_memory.dart';
part 'compose.dart';
part 'session_tools.dart';
part 'workspace_tools.dart';
part 'agent_chat.dart';
part 'cli_controls.dart';
part 'cli_session.dart';
part 'cli_profile.dart';
part 'cli_startup.dart';
part 'slash.dart';
part 'codeo_commands.dart';
part 'model_picker.dart';
part 'approval.dart';

const bridge = MethodChannel('pocket/frontend');
typedef Data = Map<String, dynamic>;
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final info = await bridge.invokeMapMethod<String, dynamic>('init') ?? {};
  runApp(Pocket(Prefs(info)));
}

class Prefs extends ChangeNotifier {
  Prefs(Data info)
    : version = info['version'] ?? 'dev',
      start = info['tab'] ?? '/',
      shared = info['shared'] == true,
      active = info['active'] == true,
      data = Map<String, String>.from(info['prefs'] ?? {}),
      password = info['password'] ?? '',
      port = info['port'] ?? 0 {
    if (port > 0)
      engine = Engine(
        port: port,
        username: 'phanthy-codeo',
        password: password,
      );
  }
  final bool shared, active;
  final int port;
  final String password, start, version;
  final Map<String, String> data;
  // Deliberately scoped to this Flutter workspace. Never write prompts,
  // partial commands or selection ranges to Android preferences.
  late final selections = _SelectionMemory(this);
  final recentErrors = <(String, String)>{};
  late final alerts = _TaskAlerts(this);
  final drafts = <(String, String?), TextEditingValue>{};
  Engine? engine;
  String get directory =>
      data[shared ? 'remoteDir' : 'dir'] ?? '/root/workspace';
  String get ui => data['ui'] ?? 'Noto';
  String get mono => data['mono'] ?? 'Maple';
  String get theme => data['theme'] ?? 'system';
  double get size =>
      (double.tryParse(data['size'] ?? '') ?? 16.0).clamp(14.0, 22.0);
  double get codeSize =>
      (double.tryParse(data['codeSize'] ?? '') ?? 14.0).clamp(11.0, 20.0);
  bool yes(String key, [bool fallback = false]) =>
      data[key] == null ? fallback : data[key] == 'true';
  void restoreNoticePreference(bool value) {
    data['taskNotices'] = value.toString();
    notifyListeners();
  }

  Future<void> change(String key, Object value) async {
    data[key] = value.toString();
    notifyListeners();
    await bridge.invokeMethod('save', {'key': key, 'value': data[key]});
  }

  @override
  void dispose() {
    alerts.stop();
    drafts.clear();
    engine?.close();
    super.dispose();
  }
}

Future<void> exitTo(String op) => bridge.invokeMethod('exit', {'action': op});
Future<void> openWeb(
  BuildContext c,
  String directory, [
  String? sessionID,
  Data? selection,
  void Function(Data)? onChoice,
]) async {
  FocusManager.instance.primaryFocus?.unfocus();
  try {
    final result = await bridge.invokeMethod<Object?>('exit', {
      'action': 'web',
      'directory': directory,
      if (sessionID != null) 'sessionID': sessionID,
      if (selection != null) 'selection': selection,
    });
    if (c.mounted && result is Map) {
      final data = _SelectionMemory._strip(Map<String, dynamic>.from(result));
      if (data['modelID'] != null && data['providerID'] != null)
        onChoice?.call(data);
    }
  } on PlatformException catch (e) {
    if (c.mounted) note(c, fault(e));
  }
}

String leaf(String dir) => dir == '/' ? '/' : dir.split('/').last;
String fault(Object e) => e is EngineException
    ? e.message
    : e is PlatformException
    ? (e.message ?? '操作未完成')
    : '未能完成操作，请检查本机服务。';
void note(BuildContext c, String msg) {
  if (!c.mounted) return;
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
}

Future<T?> push<T>(BuildContext c, Widget page) =>
    Navigator.of(c).push<T>(MaterialPageRoute(builder: (_) => page));
ColorScheme colors(BuildContext c) => Theme.of(c).colorScheme;

class Pocket extends StatelessWidget {
  const Pocket(this.p, {super.key});
  final Prefs p;
  SystemUiOverlayStyle bars(Brightness brightness, Color surface) =>
      (brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark)
          .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: surface,
            systemNavigationBarIconBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
          );

  ThemeData style(Brightness light) {
    final dark = light == Brightness.dark;
    var scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF087866),
      brightness: light,
    );
    scheme = scheme.copyWith(
      primary: dark ? const Color(0xFF80E6C9) : const Color(0xFF087866),
      surface: dark ? const Color(0xff19272F) : Colors.white,
      onSurface: dark ? const Color(0xffe6eef3) : const Color(0xff122439),
      outlineVariant: dark ? const Color(0xff354851) : const Color(0xffe0e7eb),
    );
    final surface = dark ? const Color(0xff101a21) : const Color(0xfff4f6fa);
    return ThemeData(
      useMaterial3: true,
      brightness: light,
      colorScheme: scheme,
      fontFamily: p.ui == 'system' ? null : p.ui,
      fontFamilyFallback: p.ui == 'system' ? null : const ['Noto'],
      scaffoldBackgroundColor: surface,
      appBarTheme: AppBarTheme(
        systemOverlayStyle: bars(light, surface),
        backgroundColor: surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 19,
          fontFamily: p.ui == 'system' ? null : p.ui,
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        modalBackgroundColor: scheme.surface,
        dragHandleColor: scheme.outlineVariant,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
        minVerticalPadding: 10,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 69,
        backgroundColor: scheme.surface,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: p,
    builder: (c, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Phanthy Pocket',
      theme: style(Brightness.light),
      darkTheme: style(Brightness.dark),
      themeMode: ThemeMode.values.firstWhere(
        (v) => v.name == p.theme,
        orElse: () => ThemeMode.system,
      ),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final theme = Theme.of(context);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: bars(theme.brightness, theme.scaffoldBackgroundColor),
          child: MediaQuery(
            data: media.copyWith(
              textScaler: PocketTextScaler(media.textScaler, p.size),
            ),
            child: _NoticeLifecycle(p, child!),
          ),
        );
      },
      home: switch (p.start) {
        '/account' => Account(p),
        '/settings' => Settings(p),
        '/claude' || '/codex' => CliPage(
          prefs: p,
          agent: p.start.substring(1),
          directory: p.directory,
          fontFamily: p.mono,
          fontSize: p.codeSize,
        ),
        _ => p.engine == null ? const Missing() : Shell(p),
      },
    ),
  );
}

class Missing extends StatelessWidget {
  const Missing({super.key});
  @override
  Widget build(BuildContext c) => Scaffold(
    body: Center(
      child: FilledButton(
        onPressed: () => exitTo('home'),
        child: const Text('本机连接已结束，返回工作台'),
      ),
    ),
  );
}

class Shell extends StatefulWidget {
  const Shell(this.p, {super.key});
  final Prefs p;
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  int tab = 0;
  bool asking = false;
  Future<void> back() async {
    if (asking) return;
    if (tab != 0) {
      setState(() => tab = 0);
      return;
    }
    asking = true;
    final leave = await confirm(
      context,
      '返回工作台？',
      widget.p.shared ? '共享服务仍由宿主终端控制。' : '本机服务将继续运行，可以从工作台重新打开工作区。',
      '返回工作台',
    );
    asking = false;
    if (mounted && leave) await exitTo('home');
  }

  @override
  Widget build(BuildContext c) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) back();
    },
    child: Scaffold(
      body: IndexedStack(
        index: tab,
        children: [
          Workspace(widget.p, foreground: tab == 0),
          if (tab == 1) Account(widget.p, tab: true) else const SizedBox(),
          if (tab == 2) Settings(widget.p, tab: true) else const SizedBox(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.folder_open_outlined),
            selectedIcon: Icon(Icons.folder_rounded),
            label: '工作区',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '账号',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '设置',
          ),
        ],
      ),
    ),
  );
}

class Surface extends StatelessWidget {
  final Widget child;
  const Surface({required this.child, super.key});
  @override
  Widget build(BuildContext c) => Material(
    color: colors(c).surface,
    clipBehavior: Clip.antiAlias,
    borderRadius: BorderRadius.circular(20),
    child: child,
  );
}

Future<void> _openTerminal(
  BuildContext context,
  Prefs prefs,
  String directory,
) async {
  await push<void>(
    context,
    ListenableBuilder(
      listenable: prefs,
      builder: (_, _) => TerminalPage(
        port: prefs.port,
        username: 'phanthy-codeo',
        password: prefs.password,
        directory: directory,
        fontFamily: prefs.mono,
        fontSize: prefs.codeSize,
      ),
    ),
  );
}
