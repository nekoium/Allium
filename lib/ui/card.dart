import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/model.dart';
import '../core/store.dart';
import 'theme.dart';

const cardTextStyle = TextStyle(fontSize: 15, height: 23 / 15, color: ink);

class InboxCard extends StatefulWidget {
  const InboxCard({
    super.key,
    required this.card,
    required this.store,
    this.onCopy,
    this.onDownload,
    this.onShare,
    this.progress,
    this.onTransfer,
    required this.onDelete,
    required this.onEdit,
    required this.onError,
    required this.index,
  });
  final CardRecord card;
  final CardStore store;
  final int index;
  final VoidCallback? onCopy, onDownload, onShare, onTransfer;
  final int? progress;
  final VoidCallback onDelete;
  final Future<void> Function(String) onEdit;
  final void Function(Object) onError;
  @override
  State<InboxCard> createState() => _InboxCardState();
}

class _InboxCardState extends State<InboxCard> {
  final controller = TextEditingController();
  final focus = FocusNode();
  final List<TapGestureRecognizer> recognizers = [];
  bool editing = false, expanded = false;
  static const previewLines = 6;
  double? editingHeight;
  @override
  void initState() {
    super.initState();
    focus.addListener(_blur);
  }

  void _blur() {
    if (!focus.hasFocus && editing) unawaited(commit());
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

  Widget _text() => LayoutBuilder(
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
        ellipsis: '…',
      )..layout(maxWidth: constraints.maxWidth);
      final canExpand = painter.didExceedMaxLines;
      final collapsed = canExpand && !expanded;
      if (canExpand && expanded) {
        painter.maxLines = null;
        painter.ellipsis = null;
        painter.layout(maxWidth: constraints.maxWidth);
      }
      final height = painter.height;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: editingHeight ?? height,
            width: double.infinity,
            child: editing
                ? TextField(
                    controller: controller,
                    focusNode: focus,
                    style: cardTextStyle,
                    strutStyle: const StrutStyle(fontSize: 15, height: 23 / 15),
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
                    child: Text.rich(
                      TextSpan(children: spans),
                      style: cardTextStyle,
                      maxLines: collapsed ? previewLines : null,
                      overflow: collapsed ? TextOverflow.ellipsis : null,
                    ),
                  ),
          ),
          if (canExpand)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: editing
                  ? null
                  : () => setState(() => expanded = !expanded),
              child: Text(expanded ? 'Show less' : 'Show more'),
            ),
        ],
      );
    },
  );
  Widget _image() {
    final file = widget.store.imageFile(widget.card.image!);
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxHeight: 260,
            minHeight: 80,
            minWidth: double.infinity,
          ),
          child: Image.file(
            file,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 100,
              child: Icon(Icons.broken_image_outlined),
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
    final fraction = pending ? (widget.progress ?? 0) / widget.card.size! : 0.0;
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
          Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 8),
            child: switch (widget.card.kind) {
              'text' => _text(),
              'image' => _image(),
              _ => Row(
                children: [
                  const Icon(
                    Icons.insert_drive_file_outlined,
                    size: 21,
                    color: secondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.card.name!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: cardTextStyle,
                    ),
                  ),
                ],
              ),
            },
          ),
          if (pending) ...[
            LinearProgressIndicator(value: fraction),
            Text(
              cancelled
                  ? 'Cancelled'
                  : widget.progress == null
                  ? failure ?? 'Waiting for transfer'
                  : fraction == 1
                  ? 'Verifying…'
                  : '${widget.progress} / ${widget.card.size} bytes',
            ),
          ],
          Row(
            children: [
              Expanded(
                child: ReorderableDragStartListener(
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
              ),
              if (pending && widget.onTransfer != null)
                TextButton(
                  onPressed: widget.onTransfer,
                  child: Text(
                    cancelled || failure != null ? 'Retry' : 'Cancel',
                  ),
                ),
              if (!pending && widget.onCopy != null)
                IconButton(
                  tooltip: 'Copy',
                  onPressed: widget.onCopy,
                  icon: const Icon(Icons.content_copy, size: 19, color: plum),
                ),
              if (!pending && widget.onDownload != null)
                IconButton(
                  tooltip: 'Download',
                  onPressed: widget.onDownload,
                  icon: const Icon(
                    Icons.download_outlined,
                    size: 19,
                    color: plum,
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
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline, size: 21),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
