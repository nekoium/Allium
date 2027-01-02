import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/model.dart';
import '../core/store.dart';
import 'files.dart';
import 'theme.dart';

const cardTextStyle = TextStyle(fontSize: 15, height: 23 / 15, color: ink);

// The inbox can outlive Flutter's cache entries. Keep a bounded set of
// first frames, not live streams (which would keep animations running).
class RecentPreviews {
  final _frames = <String, ui.Image>{};
  int _bytes = 0;

  ui.Image? lookup(String path) {
    final frame = _frames.remove(path);
    if (frame != null) _frames[path] = frame;
    return frame;
  }

  void remember(String path, ui.Image frame) {
    const budget = 32 * 1024 * 1024;
    final bytes = frame.width * frame.height * 4;
    if (bytes > budget || lookup(path) != null) return;
    while (_bytes + bytes > budget || _frames.length >= 64) {
      final oldest = _frames.remove(_frames.keys.first)!;
      _bytes -= oldest.width * oldest.height * 4;
      oldest.dispose();
    }
    _frames[path] = frame.clone();
    _bytes += bytes;
  }

  void clear() {
    for (final frame in _frames.values) {
      frame.dispose();
    }
    _frames.clear();
    _bytes = 0;
  }
}

ResizeImage inboxPreview(FileImage source) => ResizeImage(
  source,
  policy: ResizeImagePolicy.fit,
  width: 1280,
  height: 640,
);

class InboxCard extends StatefulWidget {
  const InboxCard({
    super.key,
    required this.card,
    required this.store,
    this.previews,
    this.focusSuspended,
    this.onCopy,
    this.copying = false,
    this.copied = false,
    this.onDownload,
    this.onShare,
    this.progress,
    this.onCancel,
    this.onRetry,
    this.retrying = false,
    required this.onDelete,
    required this.onEdit,
    required this.onError,
    required this.index,
  });
  final CardRecord card;
  final CardStore store;
  final RecentPreviews? previews;
  final int index;
  final VoidCallback? onCopy, onDownload, onShare, onCancel, onRetry;
  final bool retrying;
  final bool copying, copied;
  final int? progress;
  final VoidCallback onDelete;
  final Future<void> Function(String) onEdit;
  final bool Function()? focusSuspended;
  final void Function(Object) onError;
  @override
  State<InboxCard> createState() => _InboxCardState();
}

class _InboxCardState extends State<InboxCard> {
  final controller = TextEditingController();
  final focus = FocusNode();
  final List<TapGestureRecognizer> recognizers = [];
  bool editing = false, expanded = false;
  bool? deleting;
  static const previewLines = 6;
  double? editingHeight;
  @override
  void initState() {
    super.initState();
    focus.addListener(_blur);
  }

  void _blur() {
    if (!focus.hasFocus && editing && widget.focusSuspended?.call() != true) {
      unawaited(commit());
    }
  }

  Future<void> commit() async {
    if (!editing) return;
    final value = controller.text;
    setState(() {
      editing = false;
      editingHeight = null;
    });
    if (value != widget.card.text) await widget.onEdit(value);
  }

  @override
  void dispose() {
    for (final recognizer in recognizers) {
      recognizer.dispose();
    }
    focus.removeListener(_blur);
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  List<InlineSpan> _linkify(String text) {
    for (final recognizer in recognizers) {
      recognizer.dispose();
    }
    recognizers.clear();
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in RegExp(r'https?://[^\s<>]+').allMatches(text)) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start)));
      }
      final url = match.group(0)!;
      final recognizer = TapGestureRecognizer()
        ..onTap = () async {
          try {
            if (!await launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            )) {
              throw const FormatException('Cannot open link');
            }
          } catch (e) {
            widget.onError(e);
          }
        };
      recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: url,
          style: const TextStyle(color: plum),
          recognizer: recognizer,
        ),
      );
      start = match.end;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return spans;
  }

  Widget _text(String timestamp) => LayoutBuilder(
    builder: (context, constraints) {
      final text = widget.card.text!;
      final defaultStyle = DefaultTextStyle.of(context);
      final style = defaultStyle.style
          .merge(cardTextStyle)
          .merge(
            MediaQuery.boldTextOf(context)
                ? const TextStyle(fontWeight: FontWeight.bold)
                : null,
          );
      final spans = _linkify(text.isEmpty ? ' ' : text);
      final painter = TextPainter(
        text: TextSpan(style: style, children: spans),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        textWidthBasis: defaultStyle.textWidthBasis,
        textHeightBehavior:
            defaultStyle.textHeightBehavior ??
            DefaultTextHeightBehavior.maybeOf(context),
        maxLines: previewLines,
      )..layout(maxWidth: constraints.maxWidth - 8);
      final canExpand = painter.didExceedMaxLines;
      final collapsed = canExpand && !expanded;
      if (canExpand && expanded) {
        painter.maxLines = null;
        painter.layout(maxWidth: constraints.maxWidth - 8);
      }
      final height = painter.height;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SizedBox(
              height: editingHeight ?? height,
              width: double.infinity,
              child: editing
                  ? TextField(
                      controller: controller,
                      focusNode: focus,
                      style: cardTextStyle,
                      strutStyle: const StrutStyle(
                        fontSize: 15,
                        height: 23 / 15,
                      ),
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isCollapsed: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onTapOutside: (_) => focus.unfocus(),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        controller.text = text;
                        controller.selection = TextSelection.collapsed(
                          offset: text.length,
                        );
                        setState(() {
                          editing = true;
                          editingHeight = height;
                        });
                        focus.requestFocus();
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Text.rich(
                            TextSpan(children: spans),
                            style: cardTextStyle,
                            maxLines: collapsed ? previewLines : null,
                            overflow: TextOverflow.clip,
                          ),
                          if (collapsed)
                            const Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 36,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  key: ValueKey('note-fade'),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Color(0x00FFFFFF), Colors.white],
                                      stops: [0, .88],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          _footer(timestamp, canExpand: canExpand),
        ],
      );
    },
  );
  Widget _image() {
    final file = widget.card.file != null
        ? widget.store.attachmentFile(widget.card.file!)
        : widget.store.imageFile(widget.card.image!);
    return GestureDetector(
      onTap: () => showDialog<void>(
        context: context,
        barrierColor: ink.withValues(alpha: .94),
        builder: (context) => GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: InteractiveViewer(
                    child: Image.file(
                      file,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: double.infinity,
          height: 260,
          child: Semantics(
            image: true,
            child: Image(
              key: ValueKey(file.path),
              image: inboxPreview(FileImage(file)),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              frameBuilder: (_, child, frame, _) {
                // Both attachment and inline file names are content hashes.
                if (frame == null) {
                  final previous = widget.previews?.lookup(file.path);
                  return previous == null
                      ? const Icon(Icons.image_outlined, color: plum)
                      : RawImage(image: previous, fit: BoxFit.contain);
                }
                if (frame == 0 && child is RawImage && child.image != null) {
                  widget.previews?.remember(file.path, child.image!);
                }
                return child;
              },
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.store.pending(widget.card);
    final cancelled = pending && widget.store.cancelled(widget.card.file!);
    final failure = pending ? widget.store.failures[widget.card.file!] : null;
    final bytes = widget.progress ?? 0;
    final active =
        pending &&
        !cancelled &&
        failure == null &&
        bytes > 0 &&
        bytes < widget.card.size!;
    final time = DateTime.fromMillisecondsSinceEpoch(
      widget.card.timestamp.round(),
    );
    final timestamp =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F311B4A),
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.card.kind == 'text')
            _text(timestamp)
          else ...[
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 8),
              child: switch (widget.card.kind) {
                'image' => _image(),
                _ => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    fileIcon,
                    const SizedBox(width: 8),
                    Expanded(child: FileName(widget.card.name!)),
                  ],
                ),
              },
            ),
            if (pending) ...[
              if (active && !widget.retrying)
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 8),
                  child: LinearProgressIndicator(
                    value: bytes / widget.card.size!,
                    color: plum,
                    backgroundColor: const Color(0xFFEAE0F7),
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(3),
                    stopIndicatorRadius: 0,
                    trackGap: 0,
                  ),
                ),
              Text(
                cancelled
                    ? 'Cancelled'
                    : failure ??
                          (widget.retrying && bytes > 0
                              ? 'Paused · ${fileSize(widget.card.size!, bytes)}'
                              : active
                              ? fileSize(widget.card.size!, bytes)
                              : bytes == widget.card.size
                              ? 'Verifying…'
                              : widget.retrying
                              ? 'Retrying…'
                              : 'Waiting for transfer'),
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: secondary,
                ),
              ),
              const SizedBox(height: 8),
            ],
            _footer(
              timestamp,
              pending: pending,
              cancelled: cancelled,
              failed: failure != null,
            ),
            if (pending && !cancelled && deleting != null) _question(),
          ],
        ],
      ),
    );
  }

  Widget _question() => Padding(
    padding: const EdgeInsets.only(right: 8, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(color: outline),
        const Text(
          'Discard progress?',
          style: TextStyle(
            color: aubergine,
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
        Text(
          deleting!
              ? 'This will also delete the card.'
              : 'Restarting will download the file again.',
          style: const TextStyle(fontSize: 12, color: secondary),
        ),
        const SizedBox(height: 12),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              onPressed: () {
                final action = deleting! ? widget.onDelete : widget.onCancel;
                setState(() => deleting = null);
                action?.call();
              },
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => setState(() => deleting = null),
              child: const Text('Keep transfer'),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _footer(
    String timestamp, {
    bool pending = false,
    bool cancelled = false,
    bool failed = false,
    bool canExpand = false,
  }) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ReorderableDragStartListener(
              index: widget.index,
              enabled: !editing,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    timestamp,
                    style: const TextStyle(fontSize: 12, color: secondary),
                  ),
                ),
              ),
            ),
            if (canExpand && !editing)
              IconButton(
                tooltip: expanded ? 'Show less' : 'Show more',
                onPressed: () => setState(() => expanded = !expanded),
                icon: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 19,
                  color: plum,
                ),
              ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pending && widget.onCancel != null) ...[
              TextButton(
                onPressed: cancelled || failed
                    ? widget.onRetry
                    : () => setState(() => deleting = false),
                child: Text(
                  cancelled
                      ? 'Restart'
                      : failed
                      ? 'Retry'
                      : 'Cancel',
                ),
              ),
              const SizedBox(width: 12),
            ],
            if (!pending && widget.onCopy != null)
              IconButton(
                tooltip: widget.copying
                    ? 'Copying'
                    : widget.copied
                    ? 'Copied'
                    : 'Copy',
                onPressed: widget.onCopy,
                icon: widget.copying
                    ? const SizedBox.square(
                        dimension: 19,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: plum,
                        ),
                      )
                    : Icon(
                        widget.copied ? Icons.check : Icons.content_copy,
                        size: 19,
                        color: plum,
                      ),
              ),
            if (!pending && widget.onDownload != null)
              IconButton(
                tooltip: 'Download',
                onPressed: widget.onDownload,
                icon: Icon(
                  Icons.download_outlined,
                  size: 19,
                  color: widget.onCopy == null ? plum : secondary,
                ),
              ),
            if (!pending && widget.onShare != null)
              IconButton(
                tooltip: 'Share',
                onPressed: widget.onShare,
                icon: const Icon(Icons.share_outlined, size: 19),
              ),
            IconButton(
              tooltip: 'Delete',
              onPressed: pending && !cancelled
                  ? () => setState(() => deleting = true)
                  : widget.onDelete,
              icon: const Icon(Icons.delete_outline, size: 19),
            ),
          ],
        ),
      ],
    ),
  );
}
