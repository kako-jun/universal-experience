import '../services/preview_diagnostics.dart';

/// ライブのルーペ（#203）の 1 フレームの各段の所要時間を集計して診断ログへ出す。
///
/// 既定では何も記録しない（普段の描画は書かない、ADR 2026-11-14-preview-diagnostics-log）。
/// 環境変数 `UE_LIVE_TIMING=1` で起動したときだけ [enabled] が true になり、
/// [flushEvery] ごとに段別の件数・平均・最大を `live_timing` として 1 行にまとめて書く
/// （フレームごとには書かない。ログを埋めて肝心の記録を押し出さないため）。
///
/// 段の名前: `interval`（取得ループの 1 周の間隔）/ `read`（readFrame を待った時間）/
/// `decode`（画素 → ui.Image）/ `shader_<層数>`（段を通した時間。層数別）/
/// `shader_cancelled_<層数>`（最新優先で捨てた処理の、捨てるまでの時間）。
class LiveTimingStats {
  LiveTimingStats({
    this.flushEvery = const Duration(seconds: 1),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// 計測を有効にするか（[PreviewDiagnostics.liveTiming]。[installPreviewDiagnosticsLog] が
  /// 環境変数 `UE_LIVE_TIMING=1` で決める）。
  static bool get enabled => PreviewDiagnostics.liveTiming;

  /// アプリ共通の集計（ウィジェットが使う）。
  static final LiveTimingStats shared = LiveTimingStats();

  final Duration flushEvery;
  final DateTime Function() _now;
  final Map<String, _Agg> _aggs = {};
  DateTime? _last;

  /// [stage] に [micros]（マイクロ秒）の 1 件を足す。[enabled] が false なら何もしない。
  void add(String stage, int micros) {
    if (!enabled) return;
    _aggs.putIfAbsent(stage, _Agg.new).add(micros);
    final now = _now();
    final last = _last ??= now;
    if (now.difference(last) >= flushEvery) flush();
  }

  /// 溜めた集計を 1 行にして書き、空にする。
  void flush() {
    if (_aggs.isEmpty) return;
    final fields = <String, Object?>{};
    for (final e in _aggs.entries) {
      fields['${e.key}_n'] = e.value.count;
      fields['${e.key}_avg_ms'] = (e.value.sum / e.value.count / 1000).round();
      fields['${e.key}_max_ms'] = (e.value.max / 1000).round();
    }
    _aggs.clear();
    _last = _now();
    PreviewDiagnostics.record('live_timing', fields);
  }
}

class _Agg {
  int count = 0;
  int sum = 0;
  int max = 0;

  void add(int micros) {
    count++;
    sum += micros;
    if (micros > max) max = micros;
  }
}
