import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../rendering/live_filter_plan.dart';
import '../../rendering/live_filter_renderer.dart';
import '../../rendering/live_timing.dart';
import '../../services/live_capture_service.dart';
import '../../services/live_loupe_session.dart';
import '../../services/loupe_window_controller.dart';
import '../../services/preview_selection.dart';
import '../../services/vision_filter_state.dart';

/// ルーペ窓モードで、窓の下の画面をフィルタして窓いっぱいに映す (#180)。
///
/// [LiveLoupeSession] が共有中（[LiveLoupeState.running]）の間、表示のたびに
/// ネイティブから窓の描画域ぶんの画面（下の画面の控え）を受け取り、**フィルタ前の素の絵を
/// 撮れ次第すぐ描く**（窓を動かす間の追従を遅らせない、#203）。そのうえで別系統で
/// [previewPipelineSteps]（段順・強度 0 を除く・原画比較中は空）を
/// [planLiveFilters] で GPU シェーダの段に分けて順に通す（段取りは
/// `lib/rendering/live_filter_renderer.dart`）。GPU で描けない層は飛ばす（HUD が
/// 「静止画プレビューのみ」と出す）。仕上がったら素の絵と差し替える。処理中に新しい
/// フレームが来たら古い処理は捨て、最新だけを仕上げる（窓を止めるとフィルタが揃う）。
///
/// ルーペ窓モード以外では何も描かない。共有の失敗はスナックバーで知らせる。
class LiveLoupeView extends StatefulWidget {
  const LiveLoupeView({super.key});

  /// Dart へ渡す 1 フレームの画素数の上限。これを超える窓（全画面の 4K など）は
  /// ネイティブ側で間引く（MethodChannel のコピーとシェーダの負荷を抑える）。
  static const int maxPixels = 2560 * 1440;

  @override
  State<LiveLoupeView> createState() => _LiveLoupeViewState();
}

class _LiveLoupeViewState extends State<LiveLoupeView> {
  LiveLoupeSession? _session;
  VisionFilterState? _visionState;
  bool _looping = false;
  ui.Image? _raw;
  ui.Image? _shown;
  Stopwatch? _lap;

  /// いま映っているのがフィルタ済みの絵か（素ではないか）。
  bool _shownFiltered = false;

  /// 前回の素のフレームを受けた時点の、窓の移動・リサイズの回数。
  int _lastMotion = 0;

  /// フィルタの世代。素の新フレーム・層の変更のたびに進み、古い処理の結果を採らない。
  int _filterSeq = 0;

  /// 走っているフィルタを取り消す世代。層が変わったとき・窓が動いたときだけ進める。
  /// 窓が動いていない間の新フレームでは進めない（進めると、フィルタ時間がフレーム間隔より
  /// 長いとき毎回取り消されて、フィルタ済みが一度も仕上がらず古い 1 枚で凍る）。
  int _cancelGen = 0;
  int _filterDone = 0;
  bool _filtering = false;

  /// 画像を捨てるたびに進める。走っていた [_tick] は、自分が始めた時の値と違えば
  /// 結果を書き戻さない（idle で捨てた後に古い絵が残らないように）。
  int _epoch = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = context.read<LiveLoupeSession>();
    if (!identical(session, _session)) {
      _session?.removeListener(_onSession);
      _session = session..addListener(_onSession);
    }
    final visionState = context.read<VisionFilterState>();
    if (!identical(visionState, _visionState)) {
      _visionState?.removeListener(_onVision);
      _visionState = visionState..addListener(_onVision);
    }
    _syncSession();
  }

  void _onSession() {
    _syncSession();
    if (mounted) setState(() {});
  }

  /// 失敗の通知・描画ループの開始・画像の破棄。build 中（didChangeDependencies）
  /// からも呼ぶので setState はしない。
  void _syncSession() {
    final session = _session;
    if (session == null || !mounted) return;
    final error = session.lastError;
    if (error != null) {
      session.clearError();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(_errorText(l10n, error))),
        );
      });
    }
    if (session.state == LiveLoupeState.running && !_looping) {
      unawaited(_loop());
    }
    if (session.state == LiveLoupeState.idle) _clearImages();
  }

  static String _errorText(AppLocalizations l10n, LiveCaptureError error) =>
      switch (error) {
        LiveCaptureError.denied => l10n.liveCaptureErrorDenied,
        LiveCaptureError.unavailable => l10n.liveCaptureErrorUnavailable,
        LiveCaptureError.failed => l10n.liveCaptureErrorFailed,
        LiveCaptureError.stopped => l10n.liveCaptureErrorStopped,
      };

  void _clearImages() {
    ++_epoch;
    _raw?.dispose();
    _raw = null;
    _shown?.dispose();
    _shown = null;
    _shownFiltered = false;
  }

  /// 共有中のあいだ、表示のたびに 1 枚受け取ってフィルタする。重ならないよう
  /// 1 本だけ回す。
  Future<void> _loop() async {
    _looping = true;
    try {
      while (mounted && _session?.state == LiveLoupeState.running) {
        try {
          await _tick();
        } catch (_) {
          // 描画の失敗（シェーダの読み込み・適用など）を未処理のまま捨ててループを
          // 黙って終わらせない。共有を止めて failed で設定窓へ戻す（スナックバーで出る）。
          _session?.reportRenderFailure();
          break;
        }
        if (!mounted) break;
        await SchedulerBinding.instance.endOfFrame;
      }
    } finally {
      _looping = false;
    }
  }

  /// 撮れ次第、フィルタ前の素の絵をそのまま描く（#203）。フィルタは [_requestFilter]
  /// で別系統に任せ、ここでは待たない（待つと窓を動かす間の追従が遅れてガクガクする）。
  Future<void> _tick() async {
    final session = _session;
    if (session == null || _visionState == null) return;
    final loupe = context.read<LoupeWindowController>();
    final epoch = _epoch;
    // await の後で、画像を捨てた（idle 等）・破棄されたなら結果を使わない。
    bool stale() =>
        !mounted || epoch != _epoch || session.state != LiveLoupeState.running;
    final timing = LiveTimingStats.shared;
    final lap = _lap;
    if (lap != null) timing.add('interval', lap.elapsedMicroseconds);
    _lap = Stopwatch()..start();
    LiveCaptureFrame? frame;
    final readWatch = Stopwatch()..start();
    try {
      frame =
          await session.backend.readFrame(maxPixels: LiveLoupeView.maxPixels);
    } catch (_) {
      frame = null;
    }
    timing.add('read', readWatch.elapsedMicroseconds);
    if (stale() || frame == null) return;
    final decodeWatch = Stopwatch()..start();
    final image = await decodeLiveRgba(frame.pixels, frame.width, frame.height);
    timing.add('decode', decodeWatch.elapsedMicroseconds);
    if (stale()) {
      image.dispose();
      return;
    }
    _raw?.dispose();
    _raw = image;
    // 窓が動いたとき（または層が無いとき）は、素をすぐ描く（窓を動かす間の追従を遅らせない）。
    // 窓が動いていないのに背面の動画だけが更新されたときは、新しいフィルタ済みが出るまで
    // 前のフィルタ済みを出し続け、素とフィルタ済みの交互表示（ちらつき）を避ける。
    final motion = loupe.windowMotionCount;
    final moved = motion != _lastMotion;
    _lastMotion = motion;
    final hasLayers =
        planLiveFilters(previewPipelineSteps(_visionState!)).passes.isNotEmpty;
    // 窓が動いた: 走っている（古い位置の）フィルタは捨てて、素を出し、最新で掛け直す。
    if (moved) ++_cancelGen;
    if (moved || !_shownFiltered || !hasLayers) {
      setState(() {
        final old = _shown;
        _shown = image.clone();
        _shownFiltered = false;
        old?.dispose();
      });
    }
    _requestFilter();
  }

  /// 現在の素のフレームに、今の層を掛け直すよう頼む。常に 1 本だけ走らせ、最新を 1 つだけ
  /// 待たせる（[_filterSeq]）。走っている処理は取り消さず仕上げて採用し（窓が動いていなければ
  /// 少し古い絵でよい）、仕上がったらその時点の最新の素で掛け直す。取り消すのは
  /// [_cancelGen] が進んだとき（層の変更・窓の移動）と、画像を捨てたときだけ。
  void _requestFilter() {
    ++_filterSeq;
    if (!_filtering) unawaited(_runFilter());
  }

  void _onVision() {
    if (_raw == null) return;
    ++_cancelGen; // 古い層の結果は採らない
    _requestFilter();
  }

  /// フィルタの仕上げ役。1 本だけ回し、世代が進んでいたら最新の素のフレームで
  /// やり直す。仕上がった絵は、始めた時の世代・画像の寿命と一致するときだけ差し替える。
  Future<void> _runFilter() async {
    _filtering = true;
    final session = _session;
    try {
      while (_filterDone != _filterSeq) {
        final seq = _filterSeq;
        final epoch = _epoch;
        final gen = _cancelGen;
        final raw = _raw;
        final visionState = _visionState;
        if (raw == null || visionState == null || session == null) {
          _filterDone = seq;
          break;
        }
        final plan = planLiveFilters(previewPipelineSteps(visionState));
        if (plan.passes.isEmpty) {
          // 層が無い: 素のままでよい（フィルタ済みが映っていれば素に戻す）。clone もシェーダも不要。
          if (_shownFiltered && mounted && epoch == _epoch) {
            setState(() {
              final old = _shown;
              _shown = raw.clone();
              _shownFiltered = false;
              old?.dispose();
            });
          }
          _filterDone = seq;
          continue;
        }
        // 素のフレームは新しいフレームで破棄されうるので、処理用に別の参照を持つ。
        final source = raw.clone();
        bool cancelled() =>
            !mounted ||
            epoch != _epoch ||
            gen != _cancelGen ||
            session.state != LiveLoupeState.running;
        final watch = Stopwatch()..start();
        ui.Image? filtered;
        try {
          filtered = await applyLiveShaderPasses(source, plan.passes,
              isCancelled: cancelled);
        } catch (_) {
          source.dispose();
          // 描画の失敗は黙って捨てず、共有を止めて failed で設定窓へ戻す。
          if (mounted && epoch == _epoch) session.reportRenderFailure();
          return;
        }
        final n = plan.passes.length;
        LiveTimingStats.shared.add(
            filtered == null ? 'shader_cancelled_$n' : 'shader_$n',
            watch.elapsedMicroseconds);
        if (filtered == null || cancelled()) {
          if (filtered != null && !identical(filtered, source)) {
            filtered.dispose();
          }
          source.dispose();
          // 捨てた（層の変更・窓の移動・停止）。要求が残っていればループの先頭で最新をやり直す。
          if (!mounted || epoch != _epoch) {
            _filterDone = _filterSeq;
            break;
          }
          if (gen == _cancelGen) _filterDone = seq; // 取り消しでなければ停止中（state）
          continue;
        }
        setState(() {
          final old = _shown;
          _shown = filtered;
          _shownFiltered = true;
          old?.dispose();
        });
        if (!identical(filtered, source)) source.dispose();
        _filterDone = seq;
      }
    } finally {
      _filtering = false;
    }
  }

  @override
  void dispose() {
    _session?.removeListener(_onSession);
    _visionState?.removeListener(_onVision);
    _clearImages();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loupeWindow = context.watch<LoupeWindowController>();
    if (loupeWindow.appMode != AppMode.loupe) return const SizedBox.shrink();
    final shown = _shown;
    final scheme = Theme.of(context).colorScheme;
    if (shown == null) {
      final l10n = AppLocalizations.of(context)!;
      return ColoredBox(
        color: scheme.surface,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              l10n.liveLoupeWaiting,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurface),
            ),
          ),
        ),
      );
    }
    // 窓の描画域ぶんの画面なので、窓いっぱいに引き伸ばせば画面と同じ縮尺になる。
    return Semantics(
      image: true,
      label: AppLocalizations.of(context)!.liveLoupeImageLabel,
      child: RawImage(image: shown, fit: BoxFit.fill),
    );
  }
}
