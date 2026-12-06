import 'dart:async';

import 'package:characters/characters.dart';

import 'model.dart';

/// Windows balloons allow 255 UTF-16 units, excluding the terminator.
String notificationText(String text, {int limit = 255}) {
  final clean = text.replaceAll(RegExp(r'[\s\x00-\x1f\x7f]+'), ' ').trim();
  if (clean.length <= limit) return clean;
  final output = StringBuffer();
  for (final grapheme in clean.characters) {
    if (output.length + grapheme.length > limit - 1) break;
    output.write(grapheme);
  }
  return '$output…';
}

class CardNotification {
  CardNotification(this.card, this.count);
  final CardRecord card;
  final int count;
  String get body => notificationText(
    '${count > 1 ? '$count cards received · ' : ''}'
    '${switch (card.kind) {
      'image' => 'Image received',
      'file' => card.name ?? 'File received',
      _ => card.text ?? '',
    }}',
  );
}

/// A fixed window coalesces a burst without postponing a continuous stream.
class NotificationBatcher {
  NotificationBatcher(
    this.deliver, {
    this.delay = const Duration(milliseconds: 700),
  });
  final void Function(CardNotification) deliver;
  final Duration delay;
  final Map<String, CardRecord> _cards = {};
  Timer? _timer;

  void add(CardRecord card) {
    _cards.remove(card.id);
    _cards[card.id] = card;
    _timer ??= Timer(delay, () {
      final batch = CardNotification(_cards.values.last, _cards.length);
      _cards.clear();
      _timer = null;
      deliver(batch);
    });
  }

  void close() {
    _timer?.cancel();
    _cards.clear();
  }
}
