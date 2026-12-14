import 'dart:async';

import 'package:flutter/material.dart';

/// Browses paths in the connected Linux guest. Only the confirm button
/// returns a path. Navigation never opens or creates a project.
class FolderPicker extends StatefulWidget {
  const FolderPicker({
    super.key,
    required this.initial,
    required this.listFolders,
  });

  final String initial;
  final Future<List<String>> Function(String directory) listFolders;

  @override
  State<FolderPicker> createState() => _FolderPickerState();
}

String _normalize(String path) {
  final parts = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return '/${parts.join('/')}';
}

String _leaf(String path) => path.substring(path.lastIndexOf('/') + 1);

class _FolderPickerState extends State<FolderPicker> {
  final _crumbs = ScrollController();
  final _filter = TextEditingController();
  late String _directory;
  List<String>? _folders;
  String _query = '';
  bool _showHidden = false;
  bool _failed = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _directory = _normalize(widget.initial);
    _readCurrent();
  }

  @override
  void dispose() {
    _crumbs.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _readCurrent() {
    final revision = ++_revision;
    final path = _directory;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _revision || !_crumbs.hasClients) return;
      _crumbs.jumpTo(_crumbs.position.maxScrollExtent);
    });
    unawaited(_read(path, revision));
  }

  Future<void> _read(String path, int revision) async {
    try {
      final raw = await widget.listFolders(path);
      if (!mounted || revision != _revision) return;
      final children =
          raw
              .where((item) => item.startsWith('/') && !item.contains('\u0000'))
              .map(_normalize)
              .where((item) => item != path)
              .toSet()
              .toList()
            ..sort((a, b) {
              final order = _leaf(
                a,
              ).toLowerCase().compareTo(_leaf(b).toLowerCase());
              return order == 0 ? a.compareTo(b) : order;
            });
      setState(() => _folders = children);
    } catch (_) {
      if (!mounted || revision != _revision) return;
      // Transport errors can contain private request metadata.
      setState(() => _failed = true);
    }
  }

  void _open(String path) {
    FocusScope.of(context).unfocus();
    _filter.clear();
    setState(() {
      _directory = path;
      _query = '';
      _folders = null;
      _failed = false;
    });
    _readCurrent();
  }

  Future<void> _jump() async {
    FocusScope.of(context).unfocus();
    final path = await showDialog<String>(
      context: context,
      builder: (_) => _PathDialog(initial: _directory),
    );
    if (mounted && path != null) _open(path);
  }

  void _clearFilter() {
    _filter.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: colors.surface,
        leading: IconButton(
          tooltip: '取消',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('选择文件夹'),
        actions: [
          IconButton(
            tooltip: '输入路径',
            icon: const Icon(Icons.edit_location_alt_outlined),
            onPressed: _jump,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            Material(
              color: colors.surface,
              child: Column(
                children: [
                  _breadcrumbs(colors),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('folder-filter'),
                            controller: _filter,
                            textInputAction: TextInputAction.search,
                            autocorrect: false,
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: InputDecoration(
                              hintText: '筛选当前目录',
                              filled: true,
                              fillColor: colors.surfaceContainerLow,
                              border: OutlineInputBorder(
                                borderSide: BorderSide.none,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清除筛选',
                                      onPressed: _clearFilter,
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 12,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: _showHidden ? '隐藏点号文件夹' : '显示隐藏文件夹',
                          isSelected: _showHidden,
                          selectedIcon: Icon(
                            Icons.visibility_outlined,
                            color: colors.primary,
                          ),
                          icon: const Icon(Icons.visibility_off_outlined),
                          onPressed: () =>
                              setState(() => _showHidden = !_showHidden),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _contents(colors)),
          ],
        ),
      ),
      bottomNavigationBar: _selection(colors),
    );
  }

  Widget _breadcrumbs(ColorScheme colors) {
    final parts = _directory.split('/').where((s) => s.isNotEmpty).toList();
    final paths = <String>['/'];
    for (final segment in parts) {
      paths.add(paths.last == '/' ? '/$segment' : '${paths.last}/$segment');
    }
    return Row(
      children: [
        const SizedBox(width: 4),
        IconButton(
          tooltip: '上一级',
          icon: const Icon(Icons.arrow_upward_rounded),
          onPressed: paths.length <= 1
              ? null
              : () => _open(paths[paths.length - 2]),
        ),
        SizedBox(
          height: 20,
          child: VerticalDivider(width: 10, color: colors.outlineVariant),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _crumbs,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              children: [
                for (final path in paths) ...[
                  if (path != '/')
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.outline,
                    ),
                  TextButton(
                    key: ValueKey('crumb:$path'),
                    onPressed: path == _directory ? null : () => _open(path),
                    style: TextButton.styleFrom(
                      disabledForegroundColor: colors.onSurface,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(
                        path == '/' ? '根目录' : _leaf(path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _contents(ColorScheme colors) {
    final folders = _folders;
    if (_failed) {
      return _message(
        Icons.folder_off_outlined,
        '无法读取此目录',
        '请检查路径和访问权限，或返回上一级。',
        action: TextButton.icon(
          onPressed: () => _open(_directory),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('重试'),
        ),
      );
    }
    if (folders == null) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: '正在读取目录'),
      );
    }
    final query = _query.toLowerCase();
    final visible = folders.where((path) {
      final name = _leaf(path);
      return (_showHidden || !name.startsWith('.')) &&
          name.toLowerCase().contains(query);
    }).toList();
    if (visible.isEmpty) {
      if (query.isNotEmpty) {
        return _message(
          Icons.search_off_rounded,
          '未找到匹配的文件夹',
          '试试其他名称，或清除筛选。',
          action: TextButton(
            onPressed: _clearFilter,
            child: const Text('查看全部'),
          ),
        );
      }
      if (folders.isNotEmpty) {
        return _message(
          Icons.visibility_off_outlined,
          '这里只有隐藏文件夹',
          '点按筛选框旁的眼睛图标即可查看。',
        );
      }
      return _message(Icons.folder_open_outlined, '没有子文件夹', '可以选择当前目录，或返回上一级。');
    }
    return ListView.builder(
      key: ValueKey('children:$_directory'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final path = visible[index];
        const rounded = Radius.circular(16);
        return Material(
          color: colors.surface,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.vertical(
            top: index == 0 ? rounded : Radius.zero,
            bottom: index == visible.length - 1 ? rounded : Radius.zero,
          ),
          child: Column(
            children: [
              if (index != 0) const Divider(indent: 60, height: 1),
              ListTile(
                key: ValueKey('folder:$path'),
                leading: Icon(Icons.folder_rounded, color: colors.primary),
                title: Text(
                  _leaf(path),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
                onTap: () => _open(path),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _message(
    IconData icon,
    String title,
    String detail, {
    Widget? action,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              detail,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[const SizedBox(height: 8), action],
          ],
        ),
      ),
    );
  }

  Widget _selection(ColorScheme colors) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: colors.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前目录',
                      style: text.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Tooltip(
                      message: _directory,
                      child: Text(
                        _directory,
                        key: const ValueKey('folder-selection'),
                        style: text.titleSmall,
                        textDirection: TextDirection.ltr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('folder-confirm'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(100, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: _folders == null
                    ? null
                    : () => Navigator.of(context).pop<String>(_directory),
                child: const Text('选择此目录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PathDialog extends StatefulWidget {
  const _PathDialog({required this.initial});
  final String initial;

  @override
  State<_PathDialog> createState() => _PathDialogState();
}

class _PathDialogState extends State<_PathDialog> {
  late final _path = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  String? _error;

  void _submit() {
    final path = _path.text;
    if (!path.startsWith('/') || path.contains('\u0000')) {
      setState(() => _error = '请输入以 / 开头的绝对路径');
      return;
    }
    Navigator.of(context).pop<String>(_normalize(path));
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      title: const Text('输入路径'),
      content: TextField(
        key: const ValueKey('folder-path'),
        controller: _path,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.go,
        textDirection: TextDirection.ltr,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: '绝对路径',
          hintText: '/root/workspace',
          border: const OutlineInputBorder(),
          errorText: _error,
          errorMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('前往')),
      ],
    );
  }
}
