import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'appearance.dart';
import 'theme_palettes.dart';
import 'ui_kit.dart';
import 'syntax_preview.dart';
import 'follow_latest.dart';
import 'engine.dart';
import 'model_order.dart';
import 'folder_picker.dart';
import 'message_tile.dart';
import 'terminal_page.dart';
import 'cli_page.dart';
part 'settings.dart';
part 'updater.dart';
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
    updater = _UpdateController(this, info['update']);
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
  late final _UpdateController updater;
  final drafts = <(String, String?), TextEditingValue>{};
  Engine? engine;
  String get directory =>
      data[shared ? 'remoteDir' : 'dir'] ?? '/root/workspace';
  String get ui => data['ui'] ?? 'Noto';
  String get mono => data['mono'] ?? 'Maple';
  String get theme => data['theme'] ?? 'system';
  String get palette => data['palette'] ?? 'jade';
  bool get haptics => yes('haptics', true);
  bool get reduceMotion => yes('reduceMotion', false);
  bool get autoCheckUpdate => yes('autoCheckUpdate', false);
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
    updater.dispose();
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

  ThemeData style(Brightness light) => buildPocketTheme(
    PocketPalette.fromName(p.palette),
    light,
    p.ui,
    bars,
  );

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
              disableAnimations: p.reduceMotion || media.disableAnimations,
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
        onDestinationSelected: (v) {
          pocketHaptic(widget.p.haptics);
          setState(() => tab = v);
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.folder_open_outlined),
            selectedIcon: Icon(Icons.folder_rounded),
            label: '工作区',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '账号',
          ),
          NavigationDestination(
            icon: ListenableBuilder(
              listenable: widget.p.updater,
              builder: (_, _) => Badge(
                isLabelVisible: widget.p.updater.snapshot.hasActionableUpdate,
                child: const Icon(Icons.settings_outlined),
              ),
            ),
            selectedIcon: ListenableBuilder(
              listenable: widget.p.updater,
              builder: (_, _) => Badge(
                isLabelVisible: widget.p.updater.snapshot.hasActionableUpdate,
                child: const Icon(Icons.settings),
              ),
            ),
            label: '设置',
          ),
        ],
      ),
    ),
  );
}

class Surface extends StatelessWidget {
  final Widget child;
  final Color? color;
  final double radius;
  const Surface({required this.child, this.color, this.radius = 20, super.key});
  @override
  Widget build(BuildContext c) =>
      HairlineCard(color: color, radius: radius, child: child);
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
