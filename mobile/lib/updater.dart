part of 'main.dart';

const _releasesPage =
    'https://github.com/KouzakiUmi/Phanthy-Pocket/releases/latest';

bool _isSafeReleaseUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
    return false;
  }
  return uri.path == '/KouzakiUmi/Phanthy-Pocket/releases' ||
      uri.path.startsWith('/KouzakiUmi/Phanthy-Pocket/releases/');
}

class UpdateSnapshot {
  const UpdateSnapshot({
    required this.state,
    required this.currentVersion,
    required this.currentCode,
    this.version = '',
    this.tag = '',
    this.apkName = '',
    this.apkSize = 0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.sha256 = '',
    this.publishedAt = '',
    this.notes = '',
    this.releaseUrl = _releasesPage,
    this.error = '',
    this.checkedAt = 0,
    this.canInstall = false,
    this.installedCert = '',
    this.apkCert = '',
  });

  factory UpdateSnapshot.fromMap(Map<Object?, Object?> raw, String fallbackVer) {
    String str(String key, [String fallback = '']) =>
        raw[key] is String ? raw[key] as String : fallback;
    int numInt(String key) => raw[key] is num ? (raw[key] as num).toInt() : 0;
    final url = str('releaseUrl', _releasesPage);
    return UpdateSnapshot(
      state: str('state', 'idle'),
      currentVersion: str('currentVersion', fallbackVer),
      currentCode: numInt('currentCode'),
      version: str('version'),
      tag: str('tag'),
      apkName: str('apkName'),
      apkSize: numInt('apkSize'),
      downloadedBytes: numInt('downloadedBytes'),
      totalBytes: numInt('totalBytes'),
      sha256: str('sha256'),
      publishedAt: str('publishedAt'),
      notes: str('notes'),
      releaseUrl: _isSafeReleaseUrl(url) ? url : _releasesPage,
      error: str('error'),
      checkedAt: numInt('checkedAt'),
      canInstall: raw['canInstall'] == true,
      installedCert: str('installedCert'),
      apkCert: str('apkCert'),
    );
  }

  final String state;
  final String currentVersion;
  final int currentCode;
  final String version;
  final String tag;
  final String apkName;
  final int apkSize;
  final int downloadedBytes;
  final int totalBytes;
  final String sha256;
  final String publishedAt;
  final String notes;
  final String releaseUrl;
  final String error;
  final int checkedAt;
  final bool canInstall;
  final String installedCert;
  final String apkCert;

  bool get hasUpdate =>
      state == 'available' ||
      state == 'downloading' ||
      state == 'verifying' ||
      state == 'ready' ||
      state == 'signatureMismatch';

  bool get hasActionableUpdate => state == 'available' || state == 'ready';
  bool get busy =>
      state == 'checking' || state == 'downloading' || state == 'verifying';

  double? get progress {
    if (totalBytes <= 0) return null;
    return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get shortSha => sha256.length >= 12 ? sha256.substring(0, 12) : sha256;

  String get formattedProgress =>
      '${_formatBytes(downloadedBytes)} / ${_formatBytes(totalBytes > 0 ? totalBytes : apkSize)}';

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / 1048576.0).toStringAsFixed(1)} MB';
  }

  UpdateSnapshot copyWith({
    String? state,
    String? error,
  }) => UpdateSnapshot(
    state: state ?? this.state,
    currentVersion: currentVersion,
    currentCode: currentCode,
    version: version,
    tag: tag,
    apkName: apkName,
    apkSize: apkSize,
    downloadedBytes: downloadedBytes,
    totalBytes: totalBytes,
    sha256: sha256,
    publishedAt: publishedAt,
    notes: notes,
    releaseUrl: releaseUrl,
    error: error ?? this.error,
    checkedAt: checkedAt,
    canInstall: canInstall,
    installedCert: installedCert,
    apkCert: apkCert,
  );
}

class _UpdateController extends ChangeNotifier {
  _UpdateController(this.prefs, Object? initial)
    : snapshot = initial is Map
          ? UpdateSnapshot.fromMap(initial, prefs.version)
          : UpdateSnapshot(
              state: 'idle',
              currentVersion: prefs.version,
              currentCode: 0,
            ) {
    _activeHandler = this;
    bridge.setMethodCallHandler(_handleIncoming);
  }

  static _UpdateController? _activeHandler;
  final Prefs prefs;
  UpdateSnapshot snapshot;
  String? installHint;
  bool _disposed = false;

  Future<Object?> _handleIncoming(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'updateState' && call.arguments is Map) {
      _apply(call.arguments as Map<Object?, Object?>);
    }
    return null;
  }

  void _apply(Map<Object?, Object?> raw) {
    if (_disposed) return;
    snapshot = UpdateSnapshot.fromMap(raw, prefs.version);
    if (snapshot.state != 'ready') installHint = null;
    notifyListeners();
  }

  Future<void> check() async {
    if (_disposed || snapshot.busy) return;
    installHint = null;
    snapshot = snapshot.copyWith(state: 'checking', error: '');
    notifyListeners();
    try {
      final raw = await bridge.invokeMapMethod<Object?, Object?>('checkUpdate');
      if (raw != null) _apply(raw);
    } on MissingPluginException {
      snapshot = snapshot.copyWith(
        state: 'error',
        error: '当前环境不支持在线检查更新。',
      );
      notifyListeners();
    } on PlatformException catch (e) {
      snapshot = snapshot.copyWith(
        state: 'error',
        error: e.message ?? '检查更新失败，请稍后重试。',
      );
      notifyListeners();
    }
  }

  Future<void> download() async {
    if (_disposed || snapshot.busy) return;
    installHint = null;
    try {
      final raw = await bridge.invokeMapMethod<Object?, Object?>(
        'downloadUpdate',
      );
      if (raw != null) _apply(raw);
    } on MissingPluginException {
      snapshot = snapshot.copyWith(
        state: 'error',
        error: '当前环境不支持下载更新。',
      );
      notifyListeners();
    } on PlatformException catch (e) {
      snapshot = snapshot.copyWith(
        state: 'error',
        error: e.message ?? '启动下载失败，请稍后重试。',
      );
      notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (_disposed) return;
    try {
      final raw = await bridge.invokeMapMethod<Object?, Object?>(
        'cancelUpdate',
      );
      if (raw != null) _apply(raw);
    } catch (_) {}
  }

  Future<String> install() async {
    if (_disposed) return 'error';
    try {
      final res = await bridge.invokeMapMethod<Object?, Object?>(
        'installUpdate',
      );
      final status = res?['status'] is String ? res!['status'] as String : 'error';
      if (res?['snapshot'] is Map) {
        _apply(res!['snapshot'] as Map<Object?, Object?>);
      }
      installHint = switch (status) {
        'permissionRequired' => '请在系统设置中允许安装未知应用，返回后再次点击「立即安装」。',
        'missing' => '安装包缺失或已变更，请重新下载。',
        'error' => '无法调起系统安装器，可在浏览器打开发布页手动安装。',
        _ => null,
      };
      notifyListeners();
      return status;
    } on MissingPluginException {
      installHint = '当前环境不支持应用内安装。';
      notifyListeners();
      return 'error';
    } on PlatformException catch (e) {
      installHint = e.message ?? '无法调起系统安装器。';
      notifyListeners();
      return 'error';
    }
  }

  Future<void> openReleasePage() async {
    final target = _isSafeReleaseUrl(snapshot.releaseUrl)
        ? snapshot.releaseUrl
        : _releasesPage;
    try {
      await bridge.invokeMethod<void>('openLink', {'url': target});
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    if (_activeHandler == this) {
      _activeHandler = null;
      bridge.setMethodCallHandler(null);
    }
    super.dispose();
  }
}

Future<void> showUpdateSheet(BuildContext c, Prefs p) {
  if (p.updater.snapshot.state == 'idle') {
    unawaited(p.updater.check());
  }
  return showModalBottomSheet<void>(
    context: c,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _UpdateSheet(p),
  );
}

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet(this.p);
  final Prefs p;

  String _formatCheckedAt(int millis) {
    if (millis <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.month}月${dt.day}日 $hh:$mm 检查';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([p, p.updater]),
      builder: (ctx, _) {
        final t = tokensOf(ctx);
        final snap = p.updater.snapshot;
        final checked = _formatCheckedAt(snap.checkedAt);
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.84,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: t.panel,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: t.hairline),
                        ),
                        child: Center(
                          child: Image.asset('brand.png', width: 28, height: 28),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '在线更新',
                              style: Theme.of(ctx).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 3),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                PillBadge(
                                  label: '当前 v${snap.currentVersion}',
                                  color: t.inkMuted,
                                  background: t.surfaceElevated,
                                  mono: true,
                                ),
                                if (snap.hasUpdate && snap.tag.isNotEmpty) ...[
                                  Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 14,
                                    color: t.inkMuted,
                                  ),
                                  PillBadge(
                                    label: '新版本 ${snap.tag}',
                                    color: t.onPrimarySoft,
                                    background: t.primarySoft,
                                    borderColor: t.primary.withValues(
                                      alpha: 0.35,
                                    ),
                                    mono: true,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  HairlineCard(
                    color: snap.state == 'signatureMismatch'
                        ? t.statusWarn.withValues(alpha: 0.08)
                        : snap.state == 'error'
                        ? t.statusErr.withValues(alpha: 0.07)
                        : t.surface,
                    borderColor: snap.state == 'signatureMismatch'
                        ? t.statusWarn.withValues(alpha: 0.45)
                        : snap.state == 'error'
                        ? t.statusErr.withValues(alpha: 0.4)
                        : t.hairline,
                    radius: 18,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _buildBody(ctx, t, snap, checked),
                    ),
                  ),
                  const SizedBox(height: 12),
                  HairlineCard(
                    radius: 16,
                    child: SwitchListTile(
                      secondary: Icon(Icons.update_rounded, color: t.primary),
                      title: const Text('启动时自动检查更新'),
                      subtitle: const Text('每 24 小时最多在启动台静默检查一次'),
                      value: p.autoCheckUpdate,
                      onChanged: (v) {
                        pocketHaptic(p.haptics);
                        p.change('autoCheckUpdate', v);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext ctx,
    PocketTokens t,
    UpdateSnapshot snap,
    String checked,
  ) {
    final hint = p.updater.installHint;
    switch (snap.state) {
      case 'checking':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusDot(color: t.statusBusy),
                const SizedBox(width: 6),
                const Text(
                  '正在连接 GitHub 检查最新版本…',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LinearProgressIndicator(
              minHeight: 4,
              borderRadius: BorderRadius.circular(99),
            ),
          ],
        );
      case 'upToDate':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusDot(color: t.statusOk),
                const SizedBox(width: 6),
                const Text(
                  '当前已是最新版本',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            if (checked.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(checked, style: TextStyle(color: t.inkMuted, fontSize: 12)),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () {
                pocketHaptic(p.haptics);
                p.updater.check();
              },
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新检查'),
            ),
          ],
        );
      case 'available':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (snap.apkSize > 0)
                  PillBadge(
                    label: UpdateSnapshot._formatBytes(snap.apkSize),
                    icon: Icons.inventory_2_outlined,
                    color: t.ink,
                    mono: true,
                  ),
                if (snap.shortSha.isNotEmpty)
                  PillBadge(
                    label: 'SHA-256 ${snap.shortSha}',
                    icon: Icons.verified_user_outlined,
                    color: t.statusOk,
                    background: t.statusOk.withValues(alpha: 0.1),
                    borderColor: t.statusOk.withValues(alpha: 0.3),
                    mono: true,
                  ),
              ],
            ),
            if (p.shared) ...[
              const SizedBox(height: 10),
              Text(
                '当前为共享环境，升级本应用后宿主终端服务不受影响，请按需同步配套脚本。',
                style: TextStyle(fontSize: 12, color: t.inkMuted, height: 1.45),
              ),
            ],
            if (snap.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(maxHeight: 210),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: t.codeBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: t.codeBorder),
                ),
                child: SingleChildScrollView(
                  child: GptMarkdown(
                    snap.notes,
                    html: false,
                    autolink: false,
                    imageBuilder: (_, _, _, _) => const SizedBox.shrink(),
                    style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                pocketHaptic(p.haptics, light: false);
                p.updater.download();
              },
              icon: const Icon(Icons.download_rounded, size: 19),
              label: const Text('下载更新'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: p.updater.openReleasePage,
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: const Text('浏览器打开发布页'),
            ),
          ],
        );
      case 'downloading':
        final pct = snap.progress != null
            ? '${(snap.progress! * 100).round()}%'
            : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusDot(color: t.statusBusy),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '正在下载 ${snap.tag}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (pct.isNotEmpty)
                  Text(
                    pct,
                    style: TextStyle(
                      color: t.primary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: snap.progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(99),
            ),
            const SizedBox(height: 8),
            Text(
              snap.formattedProgress,
              style: TextStyle(
                color: t.inkMuted,
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: p.updater.cancel,
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text('取消下载'),
            ),
          ],
        );
      case 'verifying':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusDot(color: t.statusBusy),
                const SizedBox(width: 6),
                const Text(
                  '正在校验 SHA-256 与安装包签名…',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LinearProgressIndicator(
              minHeight: 4,
              borderRadius: BorderRadius.circular(99),
            ),
          ],
        );
      case 'ready':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.verified_rounded, color: t.statusOk, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'SHA-256 与安装包签名校验通过',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            if (hint != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: t.statusWarn.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  hint,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: t.statusWarn,
                    height: 1.45,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                pocketHaptic(p.haptics, light: false);
                p.updater.install();
              },
              icon: const Icon(Icons.system_update_rounded, size: 19),
              label: const Text('立即安装'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: p.updater.openReleasePage,
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: const Text('浏览器打开发布页'),
            ),
          ],
        );
      case 'signatureMismatch':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: t.statusWarn,
                  size: 22,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '签名证书不一致，无法直接覆盖升级',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '当前安装签名：${snap.installedCert.isEmpty ? "未知" : snap.installedCert}\n'
              '新版签名：${snap.apkCert.isEmpty ? "未知" : snap.apkCert}\n\n'
              '个人测试版与公开版使用不同签名。切换发行版前请先备份工作区数据，切勿直接清除数据。',
              style: TextStyle(
                fontSize: 12.5,
                color: t.inkMuted,
                height: 1.5,
                fontFamily: p.mono,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: p.updater.openReleasePage,
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: const Text('浏览器打开发布页'),
            ),
          ],
        );
      case 'error':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline_rounded, color: t.statusErr, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    snap.error.isEmpty ? '检查更新失败，请稍后重试。' : snap.error,
                    style: TextStyle(color: t.statusErr, height: 1.45),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                pocketHaptic(p.haptics);
                p.updater.check();
              },
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: p.updater.openReleasePage,
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: const Text('浏览器打开发布页'),
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '点击下方按钮连接 GitHub 检查最新官方发布。',
              style: TextStyle(color: t.inkMuted, height: 1.5),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                pocketHaptic(p.haptics);
                p.updater.check();
              },
              icon: const Icon(Icons.system_update_rounded, size: 19),
              label: const Text('检查更新'),
            ),
          ],
        );
    }
  }
}
