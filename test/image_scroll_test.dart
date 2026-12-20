import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:allium/ui/card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ImageCache createImageCache() => _DelayedCache();
}

// Keep Flutter's actual cache and widget lifecycle, but gate cache misses.
class _DelayedCache extends ImageCache {
  bool mixed = false;
  int misses = 0;
  final portraits = <Object, bool>{};
  final pending = <Completer<ImageInfo>, bool>{};
  @override
  ImageStreamCompleter? putIfAbsent(
    Object key,
    ImageStreamCompleter Function() loader, {
    ImageErrorListener? onError,
  }) => super.putIfAbsent(key, () {
    misses++;
    final request = Completer<ImageInfo>();
    pending[request] =
        mixed && portraits.putIfAbsent(key, () => portraits.length.isEven);
    return OneFrameImageStreamCompleter(request.future);
  }, onError: onError);

  void finish() {
    for (final request in pending.keys) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      final portrait = pending[request]!;
      request.complete(
        ImageInfo(
          image: portrait
              ? picture.toImageSync(160, 640)
              : picture.toImageSync(640, mixed ? 96 : 480),
        ),
      );
      picture.dispose();
    }
    pending.clear();
  }
}

class _Store extends CardStore {
  _Store() : super(Directory('.tmp/synthetic'), 'test');
  @override
  final cards = List.generate(
    100,
    (i) => CardRecord(
      id: '$i',
      kind: 'image',
      image: '${i.toString().padLeft(64, '0')}.png',
      timestamp: 1,
      revision: 1,
      writer: 'test',
    ),
  );
}

class _Platform extends PlatformServices {
  _Platform(super.store, this.isWindows);
  @override
  final bool isWindows;
  @override
  bool get isAndroid => !isWindows;
}

void main() {
  _Binding();
  for (final desktop in [true, false]) {
    for (final mixed in [false, true]) {
      testWidgets(
        'image return frames ${desktop ? 'desktop' : 'mobile'} mixed=$mixed',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = desktop
              ? const Size(1280, 720)
              : const Size(390, 844);
          addTearDown(tester.view.reset);
          final store = _Store();
          final app = AppController(store, _Platform(store, desktop));
          final cache = imageCache as _DelayedCache;
          cache.mixed = mixed;
          cache.portraits.clear();
          cache.misses = 0;
          cache.clear();
          cache.clearLiveImages();
          await tester.pumpWidget(AlliumApp(controller: app));
          final list = find.byType(ReorderableListView);
          final position = tester
              .state<ScrollableState>(
                find
                    .descendant(of: list, matching: find.byType(Scrollable))
                    .first,
              )
              .position;
          final anchor = find.byKey(const ValueKey('content-1'));
          final image = find.descendant(
            of: anchor,
            matching: find.byType(RawImage),
          );
          double y() => tester.getTopLeft(anchor).dy + position.pixels;
          final start = y();
          expect(cache.pending.length, inInclusiveRange(2, 12));
          Future<void> frame() => tester.pump(const Duration(milliseconds: 16));
          Future<void> finish() async {
            do {
              cache.finish();
              await frame();
              await frame();
            } while (cache.pending.isNotEmpty);
          }

          await finish();
          final loaded = y();
          final original = tester.widget<RawImage>(image).image!.clone();
          addTearDown(original.dispose);
          expect(tester.widget<RawImage>(image).fit, BoxFit.contain);
          expect(tester.getRect(list).overlaps(tester.getRect(image)), isTrue);
          final blanks = <int>[];
          final shifts = <double>[];
          for (final cold in [false, true, true]) {
            position.jumpTo(1800);
            await frame();
            await finish();
            expect(anchor, findsNothing);
            if (cold) cache.clear();
            position.jumpTo(40);
            var missing = 0;
            var drift = 0.0;
            for (var n = 0; n < 10; n++) {
              await frame();
              final pixels = tester
                  .widgetList<RawImage>(image)
                  .firstOrNull
                  ?.image;
              if (pixels == null) {
                missing++;
              } else {
                expect(
                  pixels.isCloneOf(original),
                  isTrue,
                  reason: 'wrong content at frame $n',
                );
              }
              final delta = (y() - loaded).abs();
              if (delta > drift) drift = delta;
            }
            expect(cache.pending.isNotEmpty, cold);
            blanks.add(missing);
            shifts.add(drift);
            await finish();
            expect(y(), closeTo(loaded, 0.1));
          }
          debugPrint(
            'initial drift=${loaded - start}, warm/cold/cold blanks=$blanks, drift=$shifts, misses=${cache.misses}',
          );
          expect(cache.misses, lessThan(30));
          if (!mixed) {
            // Force both caches to lose the anchor. 28 distinct 640x480
            // previews alone exceed the fallback's 32 MiB limit.
            for (var page = 2; page <= 10; page++) {
              position.jumpTo(1800.0 * page);
              await frame();
              await finish();
            }
            cache.clear();
            position.jumpTo(40);
            await frame();
            expect(
              find.descendant(
                of: anchor,
                matching: find.byIcon(Icons.image_outlined),
              ),
              findsOneWidget,
            );
            expect(image, findsNothing);
            expect(y(), closeTo(loaded, 0.1));
            await finish();
            expect(tester.widget<RawImage>(image).image, isNotNull);
            expect(y(), closeTo(loaded, 0.1));
          }
          await tester.pumpWidget(const SizedBox());
          await app.close();
          expect(blanks, [0, 0, 0]);
          expect(shifts, [0, 0, 0]);
          expect(start, closeTo(loaded, 0.1));
        },
        variant: TargetPlatformVariant.only(
          desktop ? TargetPlatform.windows : TargetPlatform.android,
        ),
      );
    }
  }

  testWidgets('recent previews evict by bytes, not just card count', (
    tester,
  ) async {
    final previews = RecentPreviews();
    final source = (await tester.runAsync(
      () => createTestImage(width: 1280, height: 640, cache: false),
    ))!;
    previews.remember('images/0', source);
    previews.remember('images/1', source);
    final oldest = previews.lookup('images/1')!;
    for (var i = 2; i < 10; i++) {
      previews.remember('images/$i', source);
    }
    final refreshed = previews.lookup('images/0')!;
    previews.remember('files/0', source);
    // 11 * 1280 * 640 * 4 exceeds 32 MiB; 10 fit. Different content
    // paths must never match even when the same card slot is reused.
    expect(previews.lookup('images/1'), isNull);
    expect(previews.lookup('files/1'), isNull);
    expect(previews.lookup('images/0'), same(refreshed));
    expect(oldest.debugDisposed, isTrue);
    previews.clear();
    expect(refreshed.debugDisposed, isTrue);
    expect(previews.lookup('images/0'), isNull);
    source.dispose();
  });
}
