import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_experience/rendering/live_filter_plan.dart';
import 'package:universal_experience/rendering/live_filter_renderer.dart';
import 'package:universal_experience/rendering/live_timing.dart';
import 'package:universal_experience/services/preview_diagnostics.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/services/preview_selection.dart';
import 'package:universal_experience/src/rust/api/sensus_bridge.dart';

import 'support/color_vision_select.dart';

/// ライブのルーペの段別計測（#203）: 診断ログへの集約と、Dart 側の段の所要時間の実測。

class _MemorySink implements PreviewDiagnosticsSink {
  final lines = <String>[];
  @override
  void write(String line) => lines.add(line);
}

void main() {
  tearDown(() {
    PreviewDiagnostics.sink = null;
    PreviewDiagnostics.liveTiming = false;
    liveUniformsProvider = visionUniforms;
  });

  test('既定（UE_LIVE_TIMING 未設定）では何も書かない', () {
    final sink = _MemorySink();
    PreviewDiagnostics.sink = sink;
    final stats = LiveTimingStats();
    stats.add('decode', 1000);
    stats.flush();
    expect(sink.lines, isEmpty);
  });

  test('有効なら 1 秒ごとに段別の件数・平均・最大を 1 行で書く', () {
    final sink = _MemorySink();
    PreviewDiagnostics.sink = sink;
    PreviewDiagnostics.liveTiming = true;
    var t = DateTime.utc(2026, 12, 2);
    final stats = LiveTimingStats(now: () => t);
    stats.add('decode', 2000);
    stats.add('decode', 4000);
    expect(sink.lines, isEmpty);
    t = t.add(const Duration(seconds: 1));
    stats.add('shader_5', 30000);
    expect(sink.lines, hasLength(1));
    expect(sink.lines.single, contains('live_timing'));
    expect(sink.lines.single, contains('decode_n=2'));
    expect(sink.lines.single, contains('decode_avg_ms=3'));
    expect(sink.lines.single, contains('decode_max_ms=4'));
    expect(sink.lines.single, contains('shader_5_n=1'));
  });

  test('環境変数 UE_LIVE_TIMING=1 の起動で有効になる', () async {
    final dir = await Directory.systemTemp.createTemp('ue_timing');
    addTearDown(() => dir.delete(recursive: true));
    await installPreviewDiagnosticsLog(dir,
        environment: {kLiveTimingEnvVar: '1'});
    expect(PreviewDiagnostics.liveTiming, isTrue);
    await installPreviewDiagnosticsLog(dir, environment: {});
    expect(PreviewDiagnostics.liveTiming, isFalse);
  });

  group('applyLiveShaderPasses の取り消し（最新優先、#203）', () {
    Future<LiveShaderPass> pass() async {
      final v = VisionFilterState();
      selectColorVisionKey(v, 'deuteranopia');
      v.setStrength(1.0);
      return planLiveFilters(previewPipelineSteps(v)).passes.first;
    }

    void useUniforms() {
      final u = [
        for (final x in (jsonDecode(
                File('test/golden/color_uniforms.json').readAsStringSync())
            as Map<String, dynamic>)['filters']['deuteranopia'] as List)
          (x as num).toDouble(),
      ];
      liveUniformsProvider = ({
        required VisionFilter filter,
        required double strength,
        required double time,
        required int width,
        required int height,
      }) =>
          Float32List.fromList(u);
    }

    Future<ui.Image> src() => decodeLiveRgba(Uint8List(4 * 4 * 4), 4, 4);

    testWidgets('最初から取り消しなら null。src は破棄しない', (tester) async {
      useUniforms();
      final p = await pass();
      await tester.runAsync(() async {
        final image = await src();
        final out =
            await applyLiveShaderPasses(image, [p, p], isCancelled: () => true);
        expect(out, isNull);
        expect(image.debugDisposed, isFalse);
        image.dispose();
      });
    });

    testWidgets('途中で取り消すと null。src は破棄せず、取り消し後は段へ進まない', (tester) async {
      useUniforms();
      final p = await pass();
      await tester.runAsync(() async {
        final image = await src();
        var uniformCalls = 0;
        final inner = liveUniformsProvider;
        liveUniformsProvider = ({
          required VisionFilter filter,
          required double strength,
          required double time,
          required int width,
          required int height,
        }) {
          uniformCalls++;
          return inner(
              filter: filter,
              strength: strength,
              time: time,
              width: width,
              height: height);
        };
        // 1 段目が終わった後（2 回目の確認）で取り消す。
        var checks = 0;
        final out = await applyLiveShaderPasses(image, [p, p, p],
            isCancelled: () => ++checks >= 2);
        expect(out, isNull);
        expect(uniformCalls, 1);
        expect(image.debugDisposed, isFalse);
        image.dispose();
      });
    });

    testWidgets('取り消されなければ従来どおり結果を返す', (tester) async {
      useUniforms();
      final p = await pass();
      await tester.runAsync(() async {
        final image = await src();
        final out =
            await applyLiveShaderPasses(image, [p], isCancelled: () => false);
        expect(out, isNotNull);
        expect(identical(out, image), isFalse);
        out!.dispose();
        image.dispose();
      });
    });

    testWidgets('段が無ければ src をそのまま返す（取り消しなし）', (tester) async {
      await tester.runAsync(() async {
        final image = await src();
        final out = await applyLiveShaderPasses(image, const []);
        expect(identical(out, image), isTrue);
        image.dispose();
      });
    });
  });

  // 実測（`UE_LIVE_BENCH=1 flutter test test/live_timing_test.dart`）。通常の
  // `flutter test` では飛ばす。flutter_tester のレンダラ上の値で、実機の GPU とは違う。
  testWidgets('Dart 側の画像化とシェーダ段の所要時間（層数別）', (tester) async {
    await tester.runAsync(() async {
      final uniforms = [
        for (final v in (jsonDecode(
                File('test/golden/color_uniforms.json').readAsStringSync())
            as Map<String, dynamic>)['filters']['deuteranopia'] as List)
          (v as num).toDouble(),
      ];
      liveUniformsProvider = ({
        required VisionFilter filter,
        required double strength,
        required double time,
        required int width,
        required int height,
      }) =>
          Float32List.fromList(uniforms);
      final vision = VisionFilterState();
      selectColorVisionKey(vision, 'deuteranopia');
      vision.setStrength(1.0);
      final pass = planLiveFilters(previewPipelineSteps(vision)).passes.first;
      final out = StringBuffer();
      for (final size in const [(1280, 720), (1920, 1080)]) {
        final w = size.$1, h = size.$2;
        final pixels = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 128);
        final sw = Stopwatch()..start();
        var image = await decodeLiveRgba(pixels, w, h);
        for (var i = 0; i < 4; i++) {
          image.dispose();
          image = await decodeLiveRgba(pixels, w, h);
        }
        final decodeMs = sw.elapsedMilliseconds / 5;
        out.write('${w}x$h decode=${decodeMs.toStringAsFixed(1)}ms');
        for (final n in const [0, 1, 5, 20]) {
          final passes = List.filled(n, pass);
          await applyLiveShaderPasses(image, passes); // ウォームアップ
          final w2 = Stopwatch()..start();
          const reps = 3;
          for (var i = 0; i < reps; i++) {
            final r = await applyLiveShaderPasses(image, passes);
            if (r != null && !identical(r, image)) r.dispose();
          }
          out.write(
              ' shader$n=${(w2.elapsedMilliseconds / reps).toStringAsFixed(1)}ms');
        }
        out.writeln();
        image.dispose();
      }
      // ignore: avoid_print
      print('LIVE_BENCH\n$out');
    });
  }, timeout: Timeout.none, skip: Platform.environment['UE_LIVE_BENCH'] != '1');
}
