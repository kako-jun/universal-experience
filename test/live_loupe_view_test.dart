import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/rendering/live_filter_plan.dart';
import 'package:universal_experience/rendering/live_filter_renderer.dart';
import 'package:universal_experience/rendering/shader_filter.dart';
import 'package:universal_experience/services/preview_selection.dart';
import 'package:universal_experience/services/live_capture_service.dart';
import 'package:universal_experience/services/live_loupe_session.dart';
import 'package:universal_experience/services/loupe_window_controller.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/src/rust/api/sensus_bridge.dart';
import 'package:universal_experience/ui/widgets/live_loupe_view.dart';

import 'support/color_vision_select.dart';
import 'support/home_screen_harness.dart';

/// ライブのルーペの描画経路（#180）: ネイティブから受け取った窓の下の画面を、選んだ層の
/// GPU シェーダに通して窓いっぱいに描く。ネイティブはフェイクにし、入力に GPU golden の
/// 入力画像を流して、描かれた画像が sensus 参照（deuteranopia_ref.png）と一致するかを見る。

class _OneFrameBackend implements LiveCaptureBackend {
  @override
  bool get needsBackdropPriming => true;

  _OneFrameBackend(this.frame);

  final LiveCaptureFrame frame;
  bool _sent = false;
  int _sequence = 0;

  @override
  set onStopped(void Function(String reason)? callback) {}

  @override
  Future<LiveCaptureAvailability> probe() async =>
      const LiveCaptureAvailability.available();

  @override
  Future<LiveCaptureStartResult> start({required String restoreToken}) async =>
      const LiveCaptureStartResult();

  @override
  Future<void> stop() async {}

  @override
  Future<int> setHidden(bool hidden) async => _sequence;

  @override
  Future<int> frameSequence() async => _sequence++;

  @override
  Future<LiveCaptureFrame?> readFrame({required int maxPixels}) async {
    if (_sent) return null;
    _sent = true;
    return frame;
  }
}

/// 最初の readFrame を [firstFrame] が完了するまで返さない（読み込み中に idle へ
/// 落ちる経路を作る）。以後は null（変化なし）。
class _HeldFrameBackend implements LiveCaptureBackend {
  @override
  bool get needsBackdropPriming => true;

  final Completer<LiveCaptureFrame?> firstFrame = Completer();
  bool firstRequested = false;
  int _sequence = 0;

  @override
  set onStopped(void Function(String reason)? callback) {}

  @override
  Future<LiveCaptureAvailability> probe() async =>
      const LiveCaptureAvailability.available();

  @override
  Future<LiveCaptureStartResult> start({required String restoreToken}) async =>
      const LiveCaptureStartResult();

  @override
  Future<void> stop() async {}

  @override
  Future<int> setHidden(bool hidden) async => _sequence;

  @override
  Future<int> frameSequence() async => _sequence++;

  @override
  Future<LiveCaptureFrame?> readFrame({required int maxPixels}) {
    if (firstRequested) return Future.value(null);
    firstRequested = true;
    return firstFrame.future;
  }
}

/// [frames] を 1 枚ずつ順に返し、尽きたら null（変化なし）。窓を動かす→止めるを再現する。
class _SeqFrameBackend implements LiveCaptureBackend {
  @override
  bool get needsBackdropPriming => true;

  _SeqFrameBackend(this.frames);

  final List<LiveCaptureFrame> frames;
  int _next = 0;
  int _sequence = 0;

  @override
  set onStopped(void Function(String reason)? callback) {}

  @override
  Future<LiveCaptureAvailability> probe() async =>
      const LiveCaptureAvailability.available();

  @override
  Future<LiveCaptureStartResult> start({required String restoreToken}) async =>
      const LiveCaptureStartResult();

  @override
  Future<void> stop() async {}

  @override
  Future<int> setHidden(bool hidden) async => _sequence;

  @override
  Future<int> frameSequence() async => _sequence++;

  @override
  Future<LiveCaptureFrame?> readFrame({required int maxPixels}) async =>
      _next < frames.length ? frames[_next++] : null;
}

LiveCaptureFrame _solid(int r, int g, int b) => LiveCaptureFrame(
      sequence: 1,
      width: 4,
      height: 4,
      pixels: Uint8List.fromList([
        for (var i = 0; i < 16; i++) ...[r, g, b, 255],
      ]),
      unprimed: false,
    );

Widget _liveApp(
  VisionFilterState vision,
  LoupeWindowController loupe,
  LiveLoupeSession session,
) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider<VisionFilterState>.value(value: vision),
        ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
        ChangeNotifierProvider<LiveLoupeSession>.value(value: session),
      ],
      child: const MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(children: [Positioned.fill(child: LiveLoupeView())]),
        ),
      ),
    );

Future<void> _settle(WidgetTester tester, [int ms = 200]) async {
  for (var i = 0; i < ms ~/ 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

Future<Uint8List> _shownPixels(WidgetTester tester) async {
  final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
  return (await tester.runAsync(() => _rgba(image)))!;
}

void _useDeuteranopiaUniforms(List<int> calls) {
  final u = _goldenUniforms('deuteranopia');
  liveUniformsProvider = ({
    required VisionFilter filter,
    required double strength,
    required double time,
    required int width,
    required int height,
  }) {
    calls.add(width);
    return Float32List.fromList(u);
  };
}

/// [frame] を直接 1 段シェーダに通した画素（期待値）。
Future<Uint8List> _expectedDeuteranopia(
    WidgetTester tester, LiveCaptureFrame frame) async {
  final pass = planLiveFilters(previewPipelineSteps(VisionFilterState()
        ..setStrength(1.0)
        ..toggle('deuteranopia')))
      .passes
      .first;
  return (await tester.runAsync(() async {
    final src = await decodeLiveRgba(frame.pixels, frame.width, frame.height);
    final out = await ShaderFilter.applyColorFilterGpu(
        src, pass.asset, _goldenUniforms('deuteranopia'));
    final bytes = await _rgba(out);
    src.dispose();
    out.dispose();
    return bytes;
  }))!;
}

Future<ui.Image> _decodeFile(String path) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  return (await codec.getNextFrame()).image;
}

Future<Uint8List> _rgba(ui.Image img) async =>
    (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();

List<double> _goldenUniforms(String key) => [
      for (final v in (jsonDecode(
              File('test/golden/color_uniforms.json').readAsStringSync())
          as Map<String, dynamic>)['filters'][key] as List)
        (v as num).toDouble(),
    ];

/// RGB の PSNR と最大差。
({double psnr, int maxDiff}) _compare(Uint8List out, Uint8List ref) {
  double sumSq = 0;
  int maxDiff = 0;
  int count = 0;
  for (int i = 0; i + 3 < out.length; i += 4) {
    for (int c = 0; c < 3; c++) {
      final d = (out[i + c] - ref[i + c]).abs();
      if (d > maxDiff) maxDiff = d;
      sumSq += d * d;
      count++;
    }
  }
  final mse = sumSq / count;
  final psnr =
      mse == 0 ? double.infinity : 10 * math.log(255 * 255 / mse) / math.ln10;
  return (psnr: psnr, maxDiff: maxDiff);
}

/// ルーペ窓のライブ表示を組み、ルーペ窓へ切り替えて最初に描かれた画像を返す。
Future<ui.Image> _pumpAndCapture(
  WidgetTester tester, {
  required VisionFilterState vision,
  required LiveCaptureBackend backend,
  required LoupeWindowController loupe,
  bool waitFiltered = false,
}) async {
  // 素の絵が先に出ることを確かめるため、フィルタの段をゲートで止めておく（#203）。
  final gate = Completer<void>();
  if (waitFiltered) liveFilterGate = () => gate.future;
  final session = LiveLoupeSession(
    loupeWindow: loupe,
    backend: backend,
    hideWindow: () async {},
    showWindow: () async {},
    pollInterval: Duration.zero,
  );
  addTearDown(session.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<VisionFilterState>.value(value: vision),
        ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
        ChangeNotifierProvider<LiveLoupeSession>.value(value: session),
      ],
      child: const MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Stack(children: [Positioned.fill(child: LiveLoupeView())]),
        ),
      ),
    ),
  );

  // ルーペ窓へ切り替えると共有が始まり、窓の真下を撮って running になる。
  await tester.runAsync(() => loupe.setAppMode(AppMode.loupe));
  RawImage? shown;
  for (var i = 0; i < 50 && shown == null; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    final found = find.byType(RawImage);
    if (found.evaluate().isNotEmpty) {
      shown = tester.widget<RawImage>(found);
    }
  }
  expect(session.state, LiveLoupeState.running);
  expect(shown, isNotNull, reason: '画面が描かれていない');
  if (waitFiltered) {
    // 素の絵が先に出る（#203）。フィルタが仕上がって差し替わるまで待つ。
    final first = shown!.image;
    gate.complete();
    for (var i = 0; i < 100; i++) {
      final now = tester.widget<RawImage>(find.byType(RawImage)).image;
      if (!identical(now, first)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    shown = tester.widget<RawImage>(find.byType(RawImage));
    expect(identical(shown.image, first), isFalse, reason: 'フィルタ済みの絵に差し替わらない');
  }
  return shown!.image!;
}

void main() {
  setUp(installHomeScreenFixtures);
  tearDown(() {
    resetHomeScreenFixtures();
    liveUniformsProvider = visionUniforms;
    liveFilterGate = null;
  });

  testWidgets('受け取った画面を段のシェーダに通し、sensus 参照と一致する絵を描く', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final uniforms = _goldenUniforms('deuteranopia');
    liveUniformsProvider = ({
      required VisionFilter filter,
      required double strength,
      required double time,
      required int width,
      required int height,
    }) =>
        Float32List.fromList(uniforms);

    final input = (await tester.runAsync(
      () => _decodeFile('test/golden/protanopia_input.png'),
    ))!;
    final pixels = (await tester.runAsync(() => _rgba(input)))!;
    final backend = _OneFrameBackend(LiveCaptureFrame(
      sequence: 1,
      width: input.width,
      height: input.height,
      pixels: pixels,
      unprimed: false,
    ));

    final loupe = LoupeWindowController(loupeModeAvailable: true);
    final vision = VisionFilterState();
    selectColorVisionKey(vision, 'deuteranopia');
    vision.setStrength(1.0);

    final shown = await _pumpAndCapture(tester,
        vision: vision, backend: backend, loupe: loupe, waitFiltered: true);
    final out = (await tester.runAsync(() => _rgba(shown)))!;
    final ref = (await tester.runAsync(
      () async => _rgba(await _decodeFile('test/golden/deuteranopia_ref.png')),
    ))!;
    expect(out.length, ref.length);
    final r = _compare(out, ref);
    // GPU golden（vision_filter_golden_test.dart）と同じ基準。
    expect(r.psnr, greaterThanOrEqualTo(30.0));
    expect(r.maxDiff, lessThanOrEqualTo(8));

    // ルーペ窓を出たら何も描かない。
    await tester.runAsync(() => loupe.setAppMode(AppMode.settings));
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
    input.dispose();
  });

  testWidgets('複数層は段順に 1 層 1 パスで重ねて通し、GPU の無い層は飛ばす', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final deuteranopia = _goldenUniforms('deuteranopia');
    // contrast_sensitivity の uniform は [uStrength] だけ（shaders/contrast_sensitivity.frag）。
    const contrast = [1.0];
    final called = <VisionFilter>[];
    liveUniformsProvider = ({
      required VisionFilter filter,
      required double strength,
      required double time,
      required int width,
      required int height,
    }) {
      called.add(filter);
      return Float32List.fromList(switch (filter) {
        VisionFilter_Deuteranopia() => deuteranopia,
        VisionFilter_ContrastSensitivity() => contrast,
        _ => throw StateError('unexpected $filter'),
      });
    };

    final input = (await tester.runAsync(
      () => _decodeFile('test/golden/protanopia_input.png'),
    ))!;
    final pixels = (await tester.runAsync(() => _rgba(input)))!;
    final backend = _OneFrameBackend(LiveCaptureFrame(
      sequence: 1,
      width: input.width,
      height: input.height,
      pixels: pixels,
      unprimed: false,
    ));

    final loupe = LoupeWindowController(loupeModeAvailable: true);
    final vision = VisionFilterState();
    selectColorVisionKey(vision, 'deuteranopia');
    vision.setStrength(1.0);
    vision.toggle('contrast_sensitivity');
    vision.toggle('vertigo'); // GPU シェーダが無い → 飛ばす
    final plan = planLiveFilters(previewPipelineSteps(vision));
    expect(plan.passes, hasLength(2));
    expect(plan.skipped, [isA<VisionFilter_Vertigo>()]);

    final shown = await _pumpAndCapture(tester,
        vision: vision, backend: backend, loupe: loupe, waitFiltered: true);
    // uniform は段順に 1 層 1 回ずつ求める（飛ばした層は求めない）。
    expect(called.map((f) => f.runtimeType),
        plan.passes.map((p) => p.filter.runtimeType));

    // 期待値: 同じ段順で 1 パスずつ直接シェーダに通した絵。
    final expected = (await tester.runAsync(() async {
      var current = input;
      for (final pass in plan.passes) {
        final u = switch (pass.filter) {
          VisionFilter_Deuteranopia() => deuteranopia,
          _ => contrast,
        };
        final next =
            await ShaderFilter.applyColorFilterGpu(current, pass.asset, u);
        if (!identical(current, input)) current.dispose();
        current = next;
      }
      final bytes = await _rgba(current);
      current.dispose();
      return bytes;
    }))!;
    final out = (await tester.runAsync(() => _rgba(shown)))!;
    final same = _compare(out, expected);
    expect(same.maxDiff, lessThanOrEqualTo(1));

    // 2 段目まで効いている（1 層だけの sensus 参照とは明らかに違う）。
    final single = (await tester.runAsync(
      () async => _rgba(await _decodeFile('test/golden/deuteranopia_ref.png')),
    ))!;
    expect(_compare(out, single).maxDiff, greaterThan(8));
    input.dispose();
  });

  testWidgets('読み込み中に共有が止まったら、遅れて届いた絵を書き戻さない', (tester) async {
    SharedPreferences.setMockInitialValues({});
    liveUniformsProvider = ({
      required VisionFilter filter,
      required double strength,
      required double time,
      required int width,
      required int height,
    }) =>
        Float32List.fromList(_goldenUniforms('deuteranopia'));
    final backend = _HeldFrameBackend();
    final loupe = LoupeWindowController(loupeModeAvailable: true);
    final vision = VisionFilterState();
    final session = LiveLoupeSession(
      loupeWindow: loupe,
      backend: backend,
      hideWindow: () async {},
      showWindow: () async {},
      pollInterval: Duration.zero,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<VisionFilterState>.value(value: vision),
          ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
          ChangeNotifierProvider<LiveLoupeSession>.value(value: session),
        ],
        child: const MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Stack(children: [Positioned.fill(child: LiveLoupeView())]),
          ),
        ),
      ),
    );

    await tester.runAsync(() => loupe.setAppMode(AppMode.loupe));
    for (var i = 0; i < 50 && !backend.firstRequested; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(backend.firstRequested, isTrue);

    // 読み込みの途中で設定窓へ戻る（idle で画像を捨てる）。
    await tester.runAsync(() => loupe.setAppMode(AppMode.settings));
    await tester.pump();
    // 遅れて絵が届く。
    final stale = Uint8List(4 * 4 * 4)..fillRange(0, 64, 200);
    backend.firstFrame.complete(LiveCaptureFrame(
      sequence: 1,
      width: 4,
      height: 4,
      pixels: stale,
      unprimed: false,
    ));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    // もう一度ルーペ窓に入っても、新しい絵が届くまでは待ちの表示（古い絵を出さない）。
    await tester.runAsync(() => loupe.setAppMode(AppMode.loupe));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(session.state, LiveLoupeState.running);
    expect(find.byType(RawImage), findsNothing);
  });

  testWidgets('描画（シェーダ）が失敗したら、ループを黙って止めず failed で設定窓へ戻す', (tester) async {
    SharedPreferences.setMockInitialValues({});
    liveUniformsProvider = ({
      required VisionFilter filter,
      required double strength,
      required double time,
      required int width,
      required int height,
    }) =>
        throw StateError('shader failed');
    final input = (await tester.runAsync(
      () => _decodeFile('test/golden/protanopia_input.png'),
    ))!;
    final pixels = (await tester.runAsync(() => _rgba(input)))!;
    final backend = _OneFrameBackend(LiveCaptureFrame(
      sequence: 1,
      width: input.width,
      height: input.height,
      pixels: pixels,
      unprimed: false,
    ));
    final loupe = LoupeWindowController(loupeModeAvailable: true);
    final vision = VisionFilterState();
    selectColorVisionKey(vision, 'deuteranopia');
    final session = LiveLoupeSession(
      loupeWindow: loupe,
      backend: backend,
      hideWindow: () async {},
      showWindow: () async {},
      pollInterval: Duration.zero,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<VisionFilterState>.value(value: vision),
          ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
          ChangeNotifierProvider<LiveLoupeSession>.value(value: session),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Stack(children: [Positioned.fill(child: LiveLoupeView())]),
          ),
        ),
      ),
    );

    await tester.runAsync(() => loupe.setAppMode(AppMode.loupe));
    for (var i = 0; i < 50 && loupe.appMode == AppMode.loupe; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump();

    expect(loupe.appMode, AppMode.settings);
    expect(session.state, LiveLoupeState.idle);
    expect(find.byType(RawImage), findsNothing);
    expect(
      find.text(
          lookupAppLocalizations(const Locale('en')).liveCaptureErrorFailed),
      findsOneWidget,
    );
    input.dispose();
  });

  group('素を先に描き、フィルタは遅れて揃う（#203）', () {
    Future<LiveLoupeSession> mount(
      WidgetTester tester,
      LiveCaptureBackend backend,
      VisionFilterState vision,
      LoupeWindowController loupe,
    ) async {
      final session = LiveLoupeSession(
        loupeWindow: loupe,
        backend: backend,
        hideWindow: () async {},
        showWindow: () async {},
        pollInterval: Duration.zero,
      );
      addTearDown(session.dispose);
      await tester.pumpWidget(_liveApp(vision, loupe, session));
      await tester.runAsync(() => loupe.setAppMode(AppMode.loupe));
      return session;
    }

    testWidgets('フィルタが遅れても素の絵が先に出て、仕上がったら差し替わる', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <int>[];
      _useDeuteranopiaUniforms(calls);
      final gate = Completer<void>();
      liveFilterGate = () => gate.future;
      final frame = _solid(200, 60, 60);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      await mount(tester, _SeqFrameBackend([frame]), vision, loupe);
      await _settle(tester);

      // フィルタはゲートで止まっているのに、素の絵（入力そのまま）は描かれている。
      expect(find.byType(RawImage), findsOneWidget);
      expect(calls, isEmpty);
      expect(await _shownPixels(tester), frame.pixels);

      gate.complete();
      await _settle(tester);
      expect(calls, hasLength(1));
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, frame))
              .maxDiff,
          lessThanOrEqualTo(1));
      expect(_compare(await _shownPixels(tester), frame.pixels).maxDiff,
          greaterThan(8));
    });

    testWidgets('窓が動いたら、走っている古いフィルタを捨てて素を出し、最新だけを仕上げる', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <int>[];
      _useDeuteranopiaUniforms(calls);
      final gate = Completer<void>();
      liveFilterGate = () => gate.future;
      final a = _solid(200, 60, 60);
      final b = _solid(40, 90, 220);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      final backend = _SeqFrameBackend([a]);
      await mount(tester, backend, vision, loupe);
      await _settle(tester);
      // 古い処理（A）が止まっている間に、窓が動いて B が来る。素は B を描く。
      loupe.onWindowMove();
      backend.frames.add(b);
      await _settle(tester);
      expect(await _shownPixels(tester), b.pixels);

      gate.complete();
      await _settle(tester, 400);
      // 仕上がったのは B のフィルタ結果（A の結果は採らない）。
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, b))
              .maxDiff,
          lessThanOrEqualTo(1));
      // 捨てた A は段まで進まない（uniform は B の 1 回だけ）。
      expect(calls, hasLength(1));
    });

    testWidgets('窓が動いていない間は、フレームが続いても実行中のフィルタを仕上げて採用し、最新で掛け直す', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <int>[];
      _useDeuteranopiaUniforms(calls);
      // 段ごとに手で解放する（フィルタ時間 > フレーム間隔の状況）。
      final gates = <Completer<void>>[];
      liveFilterGate = () {
        final c = Completer<void>();
        gates.add(c);
        return c.future;
      };
      final a = _solid(200, 60, 60);
      final b = _solid(40, 90, 220);
      final c = _solid(10, 200, 30);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      final backend = _SeqFrameBackend([a]);
      await mount(tester, backend, vision, loupe);
      await _settle(tester);
      expect(gates, hasLength(1)); // A のフィルタが走っている

      // 窓は動かないまま、背面だけ B・C と更新され続ける。
      backend.frames.addAll([b, c]);
      await _settle(tester);
      expect(gates, hasLength(1));

      // A の処理を進める。取り消されず仕上がって採用される（旧実装では毎回取り消され、仕上がらない）。
      gates[0].complete();
      await _settle(tester, 400);
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, a))
              .maxDiff,
          lessThanOrEqualTo(1));
      // その後、最新（C）の素で 1 本だけ掛け直している。
      expect(gates, hasLength(2));
      gates[1].complete();
      await _settle(tester, 400);
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, c))
              .maxDiff,
          lessThanOrEqualTo(1));
      expect(calls, hasLength(2));
    });

    testWidgets('層が 0 のときは従来どおり素のまま・シェーダを通さない', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <int>[];
      _useDeuteranopiaUniforms(calls);
      final frame = _solid(10, 200, 30);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState(); // 層なし
      await mount(tester, _SeqFrameBackend([frame]), vision, loupe);
      await _settle(tester);
      expect(await _shownPixels(tester), frame.pixels);
      expect(calls, isEmpty);
    });

    testWidgets('止まった後に層を足すと、素のまま待たずフィルタが掛かる', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <int>[];
      _useDeuteranopiaUniforms(calls);
      final frame = _solid(200, 60, 60);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      await mount(tester, _SeqFrameBackend([frame]), vision, loupe);
      await _settle(tester);
      expect(await _shownPixels(tester), frame.pixels);

      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      await _settle(tester);
      expect(calls, isNotEmpty);
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, frame))
              .maxDiff,
          lessThanOrEqualTo(1));
    });

    testWidgets('処理中に層を変えたら、古い層の結果は採らず新しい層で掛け直す', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final deuteranopia = _goldenUniforms('deuteranopia');
      final filters = <VisionFilter>[];
      liveUniformsProvider = ({
        required VisionFilter filter,
        required double strength,
        required double time,
        required int width,
        required int height,
      }) {
        filters.add(filter);
        return Float32List.fromList(switch (filter) {
          VisionFilter_Deuteranopia() => deuteranopia,
          VisionFilter_ContrastSensitivity() => const [1.0],
          _ => throw StateError('unexpected $filter'),
        });
      };
      final gate = Completer<void>();
      liveFilterGate = () => gate.future;
      final frame = _solid(200, 60, 60);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      await mount(tester, _SeqFrameBackend([frame]), vision, loupe);
      await _settle(tester);
      // 古い層（色覚）の処理が止まっている間に、層を別のものへ変える。
      vision.replaceWith('contrast_sensitivity');
      await _settle(tester);
      gate.complete();
      await _settle(tester, 400);

      expect(filters, isNotEmpty);
      expect(filters.whereType<VisionFilter_Deuteranopia>(), isEmpty,
          reason: '古い層の処理は段に進まず捨てる');
      final pass = planLiveFilters(previewPipelineSteps(vision)).passes.single;
      final expected = (await tester.runAsync(() async {
        final src =
            await decodeLiveRgba(frame.pixels, frame.width, frame.height);
        final out = await ShaderFilter.applyColorFilterGpu(
            src, pass.asset, const [1.0]);
        final bytes = await _rgba(out);
        src.dispose();
        out.dispose();
        return bytes;
      }))!;
      expect(_compare(await _shownPixels(tester), expected).maxDiff,
          lessThanOrEqualTo(1));
    });

    testWidgets('窓が動いていないときは新しいフィルタ済みが出るまで前のフィルタ済みを残し、動いたら素を出す',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      _useDeuteranopiaUniforms([]);
      final a = _solid(200, 60, 60);
      final b = _solid(40, 90, 220);
      final c = _solid(10, 200, 30);
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      final backend = _SeqFrameBackend([a]);
      await mount(tester, backend, vision, loupe);
      await _settle(tester, 400);
      final filteredA = await _expectedDeuteranopia(tester, a);
      expect(_compare(await _shownPixels(tester), filteredA).maxDiff,
          lessThanOrEqualTo(1));

      // 窓は動いていない。背面だけ更新（B）: フィルタを止めている間も、前のフィルタ済み（A）のまま。
      final gate = Completer<void>();
      liveFilterGate = () => gate.future;
      backend.frames.add(b);
      await _settle(tester);
      expect(_compare(await _shownPixels(tester), filteredA).maxDiff,
          lessThanOrEqualTo(1));
      gate.complete();
      await _settle(tester, 400);
      expect(
          _compare(await _shownPixels(tester),
                  await _expectedDeuteranopia(tester, b))
              .maxDiff,
          lessThanOrEqualTo(1));

      // 窓が動いた。次の絵（C）は、フィルタを待たず素のまま出る。
      final gate2 = Completer<void>();
      liveFilterGate = () => gate2.future;
      loupe.onWindowMove();
      backend.frames.add(c);
      await _settle(tester);
      expect(await _shownPixels(tester), c.pixels);
      gate2.complete();
      await _settle(tester, 400);
    });

    testWidgets('dispose 後に遅れてフィルタが仕上がっても例外を出さない', (tester) async {
      SharedPreferences.setMockInitialValues({});
      _useDeuteranopiaUniforms([]);
      final gate = Completer<void>();
      liveFilterGate = () => gate.future;
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      await mount(tester, _SeqFrameBackend([_solid(1, 2, 3)]), vision, loupe);
      await _settle(tester);
      expect(find.byType(RawImage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete();
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
