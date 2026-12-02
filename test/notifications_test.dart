import 'dart:async';

import 'package:allium/core/model.dart';
import 'package:allium/core/notifications.dart';
import 'package:flutter_test/flutter_test.dart';

CardRecord card(String id, {String? text, String kind = 'text'}) => CardRecord(
  id: id,
  kind: kind,
  timestamp: 1,
  revision: 1,
  writer: 'peer',
  text: text,
);

void main() {
  test('previews collapse whitespace and preserve text and URLs', () {
    expect(notificationText(' \nhello\t world\x00 '), 'hello world');
    expect(
      CardNotification(card('a', text: 'https://example.com/a'), 1).body,
      'https://example.com/a',
    );
    expect(
      CardNotification(card('a', kind: 'image'), 1).body,
      'Image received',
    );
    expect(
      CardNotification(card('a', text: 'latest'), 3).body,
      '3 cards received · latest',
    );
  });

  test(
    'Windows limit preserves surrogate pairs and whole grapheme clusters',
    () {
      expect(notificationText('a' * 255).length, 255);
      expect(notificationText('${'a' * 253}😀x'), '${'a' * 253}…');
      expect(notificationText('${'a' * 250}👨‍👩‍👧‍👦x'), '${'a' * 250}…');
      expect(notificationText('${'a' * 253}e\u0301x'), '${'a' * 253}…');
      expect(notificationText('😀' * 150).length, 255);
      expect(notificationText('a' * 1000000).length, 255);
    },
  );

  test(
    'arrival burst produces one bounded latest preview and deduplicated count',
    () async {
      final batches = <CardNotification>[];
      final delivered = Completer<void>();
      final batcher = NotificationBatcher((batch) {
        batches.add(batch);
        delivered.complete();
      }, delay: const Duration(milliseconds: 20));
      addTearDown(batcher.close);
      batcher.add(card('a', text: 'first'));
      batcher.add(card('b', text: 'second'));
      batcher.add(card('b', text: 'updated'));
      await delivered.future.timeout(const Duration(seconds: 2));
      expect(batches, hasLength(1));
      expect(batches.single.count, 2);
      expect(batches.single.body, '2 cards received · updated');
    },
  );

  test('closing cancels a pending notification', () async {
    var delivered = false;
    final batcher = NotificationBatcher(
      (_) => delivered = true,
      delay: const Duration(milliseconds: 10),
    );
    batcher.add(card('a', text: 'closed'));
    batcher.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(delivered, isFalse);
  });
}
