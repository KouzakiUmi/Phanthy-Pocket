part of 'main.dart';

const faces = {
  'system': '跟随系统',
  'Noto': '思源黑体 · Noto Sans SC',
  'Hei': '霞鹜新晰黑',
  'Wen': '霞鹜文楷',
  'Maple': 'Maple Mono NF CN',
  'IPA': 'IPAex Gothic',
};
const licenses = {
  'Noto': 'NotoSansSC-VF',
  'Hei': 'LXGWNeoXiHei',
  'Wen': 'LXGWWenKai-Regular',
  'Maple': 'MapleMono-NF-CN-Regular',
  'IPA': 'ipaexg',
};

Widget section(BuildContext c, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(6, 21, 6, 9),
  child: Text(
    text,
    style: TextStyle(
      color: colors(c).primary,
      fontWeight: FontWeight.w700,
      fontSize: 14,
    ),
  ),
);
Widget group(List<Widget> items) => Surface(
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (int i = 0; i < items.length; i++) ...[
        if (i > 0) const Divider(indent: 52),
        items[i],
      ],
    ],
  ),
);
Widget item(
  BuildContext c,
  IconData icon,
  String title,
  VoidCallback onTap, {
  String? detail,
  bool danger = false,
}) => ListTile(
  leading: Icon(icon, color: danger ? colors(c).error : colors(c).primary),
  title: Text(
    title,
    style: TextStyle(
      color: danger ? colors(c).error : null,
      fontWeight: FontWeight.w500,
    ),
  ),
  subtitle: detail == null ? null : Text(detail),
  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
  onTap: onTap,
);
Widget? goBack(bool tab) => tab
    ? null
    : IconButton(
        tooltip: '返回工作台',
        onPressed: () => exitTo('home'),
        icon: const Icon(Icons.arrow_back),
      );
Future<bool> confirm(
  BuildContext c,
  String title,
  String description,
  String yes,
) async =>
    await showDialog<bool>(
      context: c,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> chooseOne(
  BuildContext c,
  String title,
  Map<String, String> options,
  String? current, {
  bool font = false,
}) => showModalBottomSheet<String>(
  context: c,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (ctx) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * .76,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 16, 12),
            child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
              children: [
                for (final en in options.entries)
                  Material(
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(15),
                    color: en.key == current
                        ? colors(ctx).primaryContainer
                        : Colors.transparent,
                    child: ListTile(
                      selected: en.key == current,
                      title: Text(
                        en.value,
                        style: TextStyle(
                          fontFamily: font && en.key != 'system'
                              ? en.key
                              : null,
                        ),
                      ),
                      trailing: en.key == current
                          ? const Icon(Icons.check_circle_rounded)
                          : null,
                      onTap: () => Navigator.pop(ctx, en.key),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

class Settings extends StatefulWidget {
  const Settings(
    this.p, {
    super.key,
    this.tab = false,
    this.nested = false,
    this.search = false,
  });
  final Prefs p;
  final bool tab, nested, search;
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  Prefs get p => widget.p;
  String query = '';
  bool matches(String keywords) =>
      query.isEmpty || keywords.toLowerCase().contains(query);

  void openWorkspaceSettings() => push(context, _WorkspaceSettings(p));
  Future<void> face(BuildContext c, bool mono) async {
    final v = await chooseOne(
      c,
      mono ? '代码与终端字体' : '界面字体',
      mono
          ? {
              'Maple': faces['Maple']!,
              'monospace': '系统等宽',
              'IPA': faces['IPA']!,
            }
          : faces,
      mono ? p.mono : p.ui,
      font: true,
    );
    if (v != null) await p.change(mono ? 'mono' : 'ui', v);
  }

  Widget toggle(
    String key,
    String title,
    IconData icon, [
    bool fallback = false,
  ]) => SwitchListTile(
    secondary: Icon(icon, size: 22),
    title: Text(title),
    value: p.yes(key, fallback),
    onChanged: (v) => p.change(key, v),
  );
  Widget slider(
    String key,
    String title,
    double value,
    double min,
    double max,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 14, 2),
    child: Row(
      children: [
        Text(title, style: const TextStyle(fontSize: 13)),
        Expanded(
          child: Slider(
            key: ValueKey(key),
            value: value,
            min: min,
            max: max,
            divisions: (max - min).round(),
            onChanged: (v) {
              if (v != value) p.change(key, v.round());
            },
          ),
        ),
        Text(value.round().toString(), style: TextStyle(fontFamily: p.mono)),
      ],
    ),
  );
  @override
  Widget build(BuildContext c) =>
      ListenableBuilder(listenable: p, builder: (c, _) => page(c));

  Widget page(BuildContext c) {
    final cs = colors(c);
    final compact =
        MediaQuery.sizeOf(c).width < 360 ||
        MediaQuery.textScalerOf(c).scale(14) > 17;
    final workspace =
        !const ['/claude', '/codex'].contains(p.start) &&
        (matches(
              'Codeo 工作区设置 项目 新会话默认值 默认模型 默认智能体 默认思考深度 模型排序 提供商 服务器 快捷键 网页 模型目录 provider',
            ) ||
            _Catalog.values.any((e) => matches(e.keywords)));
    final appearances = matches(
      '主题 配色 外观 深色 浅色 跟随系统 暗色 亮色 夜间 青瓷 雾蓝 陶土 暮紫 逐月 皮肤 palette theme',
    );
    final fonts = matches('外观 界面字体 字体与字号 界面与对话 代码与终端字体 等宽 大小 Maple Noto 黑体 文楷');
    final chat = matches(
      '对话 消息 紧凑排版 代码自动换行 显示程序返回的推理内容 思考 回车键发送 插话 触感反馈 震动 减弱动画 动效 haptics motion',
    );
    final notices = matches('后台任务提醒 通知 审批 提问 完成 异常 系统通知设置');
    final about = matches(
      '关于 字体许可 开源 版本 更新 在线更新 检查更新 升级 新版本 update PCL Codeo Phanthy Pocket',
    );
    final service =
        p.engine != null && matches('停止工作区 打开官方网页界面 网页设置 提供商 服务器 快捷键');
    return Scaffold(
      appBar: AppBar(
        leading: widget.nested ? const BackButton() : goBack(widget.tab),
        title: widget.search
            ? TextField(
                autofocus: true,
                key: const ValueKey('settings-query'),
                decoration: const InputDecoration(
                  hintText: '搜索设置',
                  isDense: true,
                ),
                onChanged: (s) =>
                    setState(() => query = s.trim().toLowerCase()),
              )
            : const Text('设置'),
        actions: [
          if (!widget.search)
            IconButton(
              tooltip: '搜索设置',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => push(c, Settings(p, nested: true, search: true)),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 26),
          children: [
            if (!workspace &&
                !appearances &&
                !fonts &&
                !chat &&
                !notices &&
                !about &&
                !service)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('没有匹配的设置，可试试「模型」或「字体」。'),
              ),
            if (workspace) ...[
              Material(
                color: cs.panel,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  key: const ValueKey('workspace-settings'),
                  leading: Image.asset('brand.png', width: 32, height: 32),
                  title: Text(
                    'Codeo 工作区设置',
                    style: Theme.of(c).textTheme.titleMedium?.copyWith(
                      fontSize: compact ? 14 : 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    p.engine == null ? '启动方式与模型排序' : '默认模型、智能体、插件与 MCP',
                    style: TextStyle(color: cs.panelDetail),
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: cs.primary,
                  ),
                  onTap: openWorkspaceSettings,
                ),
              ),
              if (query.isNotEmpty && p.engine != null)
                for (final catalog in _Catalog.values)
                  if (matches(catalog.keywords))
                    item(
                      c,
                      catalog.icon,
                      catalog.title,
                      () => push(c, _CatalogPage(p, catalog)),
                    ),
              const SizedBox(height: 14),
            ],
            if (appearances)
              Surface(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '外观与配色',
                        style: Theme.of(c).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          visualDensity: VisualDensity.standard,
                          padding: WidgetStateProperty.all(
                            const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 11,
                            ),
                          ),
                        ),
                        segments: [
                          ButtonSegment(
                            value: 'system',
                            label: const Text('系统'),
                            icon: compact
                                ? null
                                : const Icon(
                                    Icons.brightness_auto_outlined,
                                    size: 18,
                                  ),
                          ),
                          ButtonSegment(
                            value: 'light',
                            label: const Text('浅色'),
                            icon: compact
                                ? null
                                : const Icon(Icons.wb_sunny_outlined, size: 18),
                          ),
                          ButtonSegment(
                            value: 'dark',
                            label: const Text('深色'),
                            icon: compact
                                ? null
                                : const Icon(
                                    Icons.dark_mode_outlined,
                                    size: 18,
                                  ),
                          ),
                        ],
                        selected: {p.theme},
                        onSelectionChanged: (s) {
                          pocketHaptic(p.haptics);
                          p.change('theme', s.first);
                        },
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 8,
                          children: [
                            for (final pal in PocketPalette.values)
                              Builder(
                                builder: (ctx) {
                                  final dark =
                                      Theme.of(ctx).brightness ==
                                      Brightness.dark;
                                  final active =
                                      PocketPalette.fromName(p.palette) == pal;
                                  final sw = dark
                                      ? pal.swatchDark
                                      : pal.swatchLight;
                                  final t = tokensOf(ctx);
                                  return Material(
                                    key: ValueKey('palette-${pal.id}'),
                                    color: active
                                        ? t.primarySoft
                                        : t.surfaceElevated,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      side: BorderSide(
                                        color: active
                                            ? t.primary
                                            : t.hairline,
                                        width: active ? 1.5 : 0.9,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () {
                                        pocketHaptic(p.haptics);
                                        p.change('palette', pal.id);
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 7,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: sw,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: t.surface,
                                                      width: 1.5,
                                                    ),
                                                  ),
                                                  child: const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  pal.label,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: active
                                                        ? FontWeight.w700
                                                        : FontWeight.w600,
                                                    color: active
                                                        ? t.onPrimarySoft
                                                        : t.ink,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              pal.tagline,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: t.inkMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Builder(
                        builder: (ctx) {
                          final t = tokensOf(ctx);
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: t.paper,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: t.hairline),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: t.userBubble,
                                      border: Border.all(
                                        color: t.userBubbleBorder,
                                      ),
                                      borderRadius: const BorderRadius.only(
                                        topLeft: Radius.circular(14),
                                        topRight: Radius.circular(14),
                                        bottomLeft: Radius.circular(14),
                                        bottomRight: Radius.circular(4),
                                      ),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 6,
                                      ),
                                      child: Text(
                                        '今天想写点什么？',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    StatusDot(color: t.statusOk, size: 6.5),
                                    const SizedBox(width: 5),
                                    Text(
                                      'tawcroot 已就绪',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: t.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: t.codeBg,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: t.codeBorder),
                                  ),
                                  child: Text(
                                    r'$ pcl status' +
                                        '\n' +
                                        'Phanthy Pocket  ${p.version}',
                                    style: TextStyle(
                                      fontFamily: p.mono,
                                      fontSize: p.codeSize,
                                      color: t.primary,
                                      height: 1.45,
                                    ),
                                    textScaler: PocketTextScaler.code(ctx),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            if (fonts) ...[
              section(c, '字体与字号'),
              group([
                item(
                  c,
                  Icons.text_fields_rounded,
                  '界面字体',
                  () => face(c, false),
                  detail: faces[p.ui],
                ),
                slider('size', '界面与对话', p.size, 14, 22),
                item(
                  c,
                  Icons.terminal_rounded,
                  '代码与终端字体',
                  () => face(c, true),
                  detail: faces[p.mono] ?? '系统等宽',
                ),
                slider('codeSize', '代码与终端', p.codeSize, 11, 20),
              ]),
            ],
            if (chat) ...[
              section(c, '对话与交互'),
              group([
                toggle('compact', '紧凑排版', Icons.density_small),
                toggle('codeWrap', '代码自动换行', Icons.wrap_text, true),
                toggle('showReasoning', '显示程序返回的推理内容', Icons.unfold_more),
                toggle('enter', '回车键发送', Icons.keyboard_return_rounded),
                toggle('haptics', '触感反馈', Icons.vibration_rounded, true),
                toggle('reduceMotion', '减弱动画', Icons.motion_photos_off_outlined),
              ]),
            ],
            if (notices) ...[section(c, '通知'), _NoticeOptions(p)],
            if (service) ...[
              section(c, '当前工作区'),
              group([
                item(
                  c,
                  Icons.open_in_browser,
                  '打开官方网页界面',
                  () => openWeb(c, p.directory),
                  detail: '点顶部「网页设置」或网页侧栏的设置，可管理快捷键和提供商',
                ),
                if (!p.shared)
                  item(
                    c,
                    Icons.stop_circle_outlined,
                    '停止工作区',
                    () => exitTo('stop'),
                    danger: true,
                  ),
              ]),
            ],
            if (about) ...[
              section(c, '关于'),
              group([
                ListenableBuilder(
                  listenable: p.updater,
                  builder: (ctx, _) {
                    final t = tokensOf(ctx);
                    final snap = p.updater.snapshot;
                    final badgeLabel = switch (snap.state) {
                      'ready' => '已下载',
                      'available' => '新版本',
                      'downloading' => '下载中',
                      'upToDate' => '最新',
                      _ => null,
                    };
                    final badgeColor = snap.state == 'ready'
                        ? t.statusOk
                        : snap.hasActionableUpdate
                        ? t.primary
                        : t.inkMuted;
                    return ListTile(
                      key: const ValueKey('check-update-tile'),
                      leading: Icon(
                        Icons.system_update_rounded,
                        color: colors(ctx).primary,
                      ),
                      title: const Text(
                        '检查更新',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                      subtitle: Text(
                        snap.hasUpdate && snap.tag.isNotEmpty
                            ? '当前 v${snap.currentVersion} · 可升级至 ${snap.tag}'
                            : '当前 v${snap.currentVersion} · GitHub Releases',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (badgeLabel != null) ...[
                            PillBadge(
                              label: badgeLabel,
                              color: badgeColor,
                              background: badgeColor.withValues(alpha: 0.12),
                              borderColor: badgeColor.withValues(alpha: 0.3),
                            ),
                            const SizedBox(width: 4),
                          ],
                          const Icon(Icons.chevron_right_rounded, size: 20),
                        ],
                      ),
                      onTap: () {
                        pocketHaptic(p.haptics);
                        showUpdateSheet(ctx, p);
                      },
                    );
                  },
                ),
                item(
                  c,
                  Icons.info_outline,
                  'Phanthy Pocket',
                  () => showAboutDialog(
                    context: c,
                    applicationName: 'Phanthy Pocket',
                    applicationVersion: '${p.version} · ARM64',
                    applicationIcon: Image.asset('brand.png', width: 42),
                    children: const [
                      Text(
                        '独立开发的 Android 前端。登录与启动使用官方 PCL，本应用并非 Phanthy 官方发布。',
                      ),
                    ],
                  ),
                  detail:
                      '${p.version}  ·  tawcroot  ·  PCL 0.4.4  ·  Codeo 0.2.21',
                ),
                item(
                  c,
                  Icons.article_outlined,
                  '字体许可',
                  () => push(c, const FontNotices()),
                ),
              ]),
            ],
            if (query.isEmpty) ...[
              const SizedBox(height: 20),
              Text(
                '主题和字号适用于工作台与应用内各页。官方网页和终端程序自行指定的颜色由它们各自控制。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class FontNotices extends StatelessWidget {
  const FontNotices({super.key});
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('字体许可')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          group([
            for (final e in licenses.entries)
              item(c, Icons.font_download_outlined, faces[e.key]!, () async {
                final data = await rootBundle.loadString(
                  'font-licenses/' + e.value + '.txt',
                );
                if (c.mounted)
                  push(
                    c,
                    Scaffold(
                      appBar: AppBar(title: Text(faces[e.key]!)),
                      body: SafeArea(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: SelectableText(data),
                        ),
                      ),
                    ),
                  );
              }),
          ]),
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('霞鹜新晰黑所依据的 IPAex Gothic 原版可在界面字体中选用。'),
          ),
        ],
      ),
    ),
  );
}

class Account extends StatefulWidget {
  const Account(this.p, {super.key, this.tab = false});
  final Prefs p;
  final bool tab;
  @override
  State<Account> createState() => _Account();
}

class _Account extends State<Account> with WidgetsBindingObserver {
  Prefs get p => widget.p;
  String state = '正在读取本机状态', error = '';
  bool pending = false, visible = false;
  List<String>? details;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!p.shared) read(false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && visible)
      setState(() => visible = false);
  }

  Future<void> read(bool full) async {
    if (pending) return;
    setState(() {
      pending = true;
      error = '';
      visible = false;
      details = null;
    });
    try {
      final fields = await bridge.invokeListMethod<String>(
        full ? 'account' : 'status',
      );
      if (!mounted) return;
      if (full) {
        details = fields;
      } else {
        state = fields?.firstOrNull ?? '状态未知';
      }
    } catch (e) {
      if (!full) state = '状态未知';
      error = fault(e);
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  String mask(String s) => visible
      ? s
      : s.startsWith('账号') || s.startsWith('组织')
      ? s.substring(0, 2) + '   ••••••'
      : s.replaceAll(RegExp(r'\S+@\S+'), '••••••');
  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    final logged = state == '已登录';
    return Scaffold(
      appBar: AppBar(
        leading: goBack(widget.tab),
        title: const Text('账号管理'),
        actions: [
          if (!p.shared)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '刷新本地状态',
              onPressed: pending ? null : () => read(false),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            HairlineCard(
              color: tokensOf(c).panel,
              radius: 22,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: cs.surface.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: tokensOf(c).hairline),
                          ),
                          child: Center(
                            child: Image.asset(
                              'brand.png',
                              width: 28,
                              height: 28,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Phanthy',
                                style: TextStyle(
                                  fontSize: 20,
                                  color: cs.onSurface,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              PillBadge(
                                label: p.shared ? '共享环境' : '独立环境 · tawcroot',
                                color: cs.primary,
                                background: cs.surface.withValues(alpha: 0.8),
                                borderColor: tokensOf(c).hairline,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        StatusDot(
                          color: p.shared
                              ? tokensOf(c).inkMuted
                              : logged
                              ? tokensOf(c).statusOk
                              : tokensOf(c).statusWarn,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            p.shared
                                ? '由共享环境管理'
                                : logged
                                ? '本地已登录'
                                : state,
                            style: TextStyle(
                              fontSize: 22,
                              color: cs.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      p.shared ? '使用宿主终端中的 PCL 账号' : '官方 PCL 管理登录态与模型访问',
                      style: TextStyle(color: tokensOf(c).panelDetail),
                    ),
                  ],
                ),
              ),
            ),
            if (pending) const LinearProgressIndicator(),
            if (error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(error, style: TextStyle(color: cs.error)),
              ),
            if (p.shared) ...[
              section(c, '在宿主终端管理'),
              const Surface(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    '在共享脚本所在目录运行 bash pcl-share.sh status 查看本地登录状态，运行 bash pcl-share.sh account 查询账号与积分。独立环境的账号不会同步到这里。',
                  ),
                ),
              ),
            ] else ...[
              if (logged) ...[
                section(c, '账号与用量'),
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.account_balance_wallet_outlined,
                          color: cs.primary,
                        ),
                        title: const Text('套餐与积分'),
                        subtitle: const Text('点击后由 PCL 联网查询'),
                        trailing: const Icon(Icons.cloud_download_outlined),
                        onTap: pending ? null : () => read(true),
                      ),
                      if (details != null) ...[
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 8, 12, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: () =>
                                      setState(() => visible = !visible),
                                  icon: Icon(
                                    visible
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                  label: Text(visible ? '隐藏账号' : '显示账号'),
                                ),
                              ),
                              for (final line in details!)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  child: Text(mask(line)),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              section(c, '登录与授权'),
              if (state == '未准备独立环境' && !p.active)
                group([
                  item(
                    c,
                    Icons.download_for_offline_outlined,
                    '准备环境并检查登录',
                    () => exitTo('status'),
                    detail: '离线安装本版组件，保留已有账号与工作区',
                  ),
                ])
              else if (p.active)
                group([
                  item(
                    c,
                    Icons.stop_circle_outlined,
                    '停止当前任务',
                    () => exitTo('stop'),
                    detail: '停止后可重新登录或退出账号',
                  ),
                ])
              else
                group([
                  item(
                    c,
                    Icons.login,
                    logged ? '重新登录' : '使用 PCL 登录',
                    () => exitTo('login'),
                    detail: '在系统浏览器完成授权',
                  ),
                  if (logged)
                    item(c, Icons.logout, '退出登录', () async {
                      if (await confirm(
                        c,
                        '退出 PCL 登录？',
                        '独立环境的三个程序将共用退出后的状态。项目文件会保留。',
                        '退出登录',
                      ))
                        await exitTo('logout');
                    }, danger: true),
                ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 16, 6, 0),
                child: Text(
                  '本地状态由 pcl status 提供，不能确认联网授权是否仍然有效。',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
