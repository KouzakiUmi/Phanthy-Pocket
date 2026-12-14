import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Floating control for a vertical, reversed message list. The caller owns
/// the controller and jumps to its minimum scroll extent in [onLatest].
/// Pass the latest message's stable ID as [revision], not the list length
/// (paging older messages) or content (streaming an existing message).
class FollowLatest extends StatefulWidget {
  const FollowLatest({
    super.key,
    required this.controller,
    required this.revision,
    required this.onLatest,
    required this.child,
    this.inputFocus,
  });

  final ScrollController controller;
  final Object? revision;
  final VoidCallback onLatest;
  final Widget child;
  final FocusNode? inputFocus;

  @override
  State<FollowLatest> createState() => _FollowLatestState();
}

enum _Jump { hidden, visible, unread }

class _FollowLatestState extends State<FollowLatest> {
  // Separate entry and exit thresholds stop a little movement at the edge
  // of the reading area from toggling the control repeatedly.
  static const _near = 24.0;
  final _jump = ValueNotifier(_Jump.hidden);
  bool _scheduled = false;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scroll);
    _afterLayout();
  }

  @override
  void didUpdateWidget(FollowLatest oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scroll);
      widget.controller.addListener(_scroll);
      _pending = false;
      _jump.value = _Jump.hidden;
      _afterLayout();
    } else if (oldWidget.revision != widget.revision) {
      // A first load is the baseline. A late frame must not turn a message
      // that was received at the bottom into an unread one during a drag.
      _pending =
          oldWidget.revision != null &&
          widget.revision != null &&
          _jump.value != _Jump.hidden;
      if (widget.revision == null && _jump.value == _Jump.unread) {
        _jump.value = _Jump.visible;
      }
      _afterLayout();
    }
  }

  void _afterLayout() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _measure();
    });
  }

  void _scroll() {
    // Flutter may correct the offset during layout after a resize or shrink.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _afterLayout();
    } else {
      _measure();
    }
  }

  void _measure() {
    final positions = widget.controller.positions;
    final position = positions.length == 1 ? positions.single : null;
    var next = _Jump.hidden;
    if (position != null &&
        position.hasPixels &&
        position.hasContentDimensions) {
      final range = position.maxScrollExtent - position.minScrollExtent;
      // Do not count overscroll. A short list may never reach 160 dp.
      final gap = (position.pixels - position.minScrollExtent).clamp(
        0.0,
        range,
      );
      final threshold = _jump.value == _Jump.hidden
          ? (range * .8).clamp(56.0, 160.0)
          : _near;
      if (gap > threshold) {
        next = _pending || _jump.value == _Jump.unread
            ? _Jump.unread
            : _Jump.visible;
      }
    }
    _pending = false;
    _jump.value = next;
  }

  void _latest() {
    if (_jump.value == _Jump.hidden) return;
    _pending = false;
    _jump.value = _Jump.hidden;
    widget.onLatest();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scroll);
    _jump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (event.depth == 0 && event.metrics.axis == Axis.vertical) {
            _afterLayout();
          }
          return false;
        },
        // Switching ListView's dismissal behavior when focus moves recreates
        // its Scrollable and loses position. Keep the tree stable instead.
        child: NotificationListener<ScrollStartNotification>(
          onNotification: (event) {
            final focus = widget.inputFocus;
            if (event.depth == 0 &&
                event.dragDetails != null &&
                focus != null &&
                focus.hasFocus)
              focus.unfocus();
            return false;
          },
          child: widget.child,
        ),
      ),
      // The message actions live at the left or right edge. Only the button
      // in the middle takes taps, leaving both edges and the composer free.
      Positioned(
        left: 8,
        right: 8,
        bottom: 6,
        child: Center(
          child: ValueListenableBuilder<_Jump>(
            valueListenable: _jump,
            builder: (context, state, _) {
              if (state == _Jump.hidden) return const SizedBox.shrink();
              final unread = state == _Jump.unread;
              final colors = Theme.of(context).colorScheme;
              return Tooltip(
                message: '回到最新消息',
                child: ElevatedButton(
                  key: const ValueKey('follow-latest'),
                  onPressed: _latest,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(42, 42),
                    padding: EdgeInsets.symmetric(
                      horizontal: unread ? 14 : 0,
                      vertical: 5,
                    ),
                    backgroundColor: unread ? colors.primary : colors.surface,
                    foregroundColor: unread
                        ? colors.onPrimary
                        : colors.onSurface,
                    surfaceTintColor: Colors.transparent,
                    side: unread
                        ? null
                        : BorderSide(color: colors.outlineVariant),
                    shape: const StadiumBorder(),
                    tapTargetSize: MaterialTapTargetSize.padded,
                    elevation: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.arrow_downward_rounded, size: 21),
                      if (unread) ...[
                        const SizedBox(width: 6),
                        const Flexible(
                          child: Text(
                            '有新消息',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ],
  );
}
