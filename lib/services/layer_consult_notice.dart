import '../l10n/app_localizations.dart';
import '../l10n/l10n_extensions.dart';
import '../src/rust/api/sensus_bridge.dart';
import 'vision_filter_metadata.dart';
import 'vision_filter_state.dart';
import 'vision_layer.dart';

/// [layer] 単体の受診喚起（#120）。複数層の合成（`mergeConsultInputs`）ではなく、その層だけを
/// sensus の入口（[visionFilterUrgencyProvider] / [visionFilterUrgencyEscalationProvider]）に
/// 渡して解決する。出す喚起が無ければ null。
ConsultNotice? layerConsultNotice(
  AppLocalizations l10n,
  VisionFilterState state,
  VisionLayer layer,
) {
  final filter = state.buildLayer(layer);
  return resolveConsultNotice(
    l10n,
    visionFilterUrgencyProvider(filter),
    visionFilterUrgencyEscalationProvider(filter),
  );
}

/// 複数層の受診喚起を、調整パネルに出す「まとめ」に畳む（#219）。
///
/// [items] は層の適用順に、層名と、その層単体の受診喚起（[layerConsultNotice]。救急枠が出ているときは
/// 呼び出し側が [ConsultNotice.withoutEmergency] を掛けた後のもの）を渡す。喚起の無い層は渡さなくてよい。
///
/// - **水準（緊急／早めの相談）ごとに最大 1 ブロック**。喚起文は水準ごとに完全に同文なので 1 回だけ出し、
///   どの層が理由かを [ConsultNotice.targets] に短く併記する（例「対象：緑内障・視野狭窄」）。緊急のブロックは
///   先頭で、緊急の色・太字のまま（消さない・弱めない）。
/// - **escalation の条件文は、同じ水準・同じ文を 1 行に併合**し、行末に対象の層名を付ける。層固有の条件文は
///   すべて残る（失われない）。
/// - 免責文・URL は各ブロックに持たせるが、表示は呼び出し側が 1 回だけ出す（`showDisclaimer: false`）。
///
/// 書き出し（PNG）は `mergeConsultInputs` で既に 1 つに併合済みなので、この関数は調整パネルだけが使う。
/// `mergeConsultInputs`（最大緊急度）をそのまま使わないのは、救急枠が出ているときに緊急を落とすと
/// 併合の緊急度が emergency になり、層側の「早めの相談」まで消えてしまうため。
List<ConsultNotice> summarizeLayerConsultNotices(
  AppLocalizations l10n,
  List<({String name, ConsultNotice notice})> items,
) {
  if (items.isEmpty) return const [];
  final first = items.first.notice;
  final result = <ConsultNotice>[];
  for (final urgency in [Urgency.emergency, Urgency.earlyConsultation]) {
    final messageNames = <String>[];
    String? message;
    String? header;
    final lineNames = <String, List<String>>{};
    for (final item in items) {
      final n = item.notice;
      if (n.message != null && n.urgency == urgency) {
        // 喚起文は水準ごとに完全に同文（urgencyConsultMessage が水準だけで決める）という前提。
        // 違う文が来たら黙って落とさず、debug で検出する。
        assert(message == null || message == n.message,
            '同じ水準で喚起文が違う: $message / ${n.message}');
        message ??= n.message;
        // 層名の重複排除は名前の文字列で行う（同名の別層は 1 つに数える。層名は層ごとに一意の前提）。
        if (!messageNames.contains(item.name)) messageNames.add(item.name);
      }
      for (final g in n.escalationGroups) {
        if (g.urgency != urgency) continue;
        header ??= g.header;
        for (final line in g.lines) {
          final names = lineNames.putIfAbsent(line, () => []);
          if (!names.contains(item.name)) names.add(item.name);
        }
      }
    }
    if (message == null && lineNames.isEmpty) continue;
    result.add(ConsultNotice(
      // 緊急色は喚起文が緊急のときだけ（喚起文なし・escalation だけなら resolveConsultNotice と同じく none）。
      urgency: message != null ? urgency : Urgency.none,
      message: message,
      targets: message == null ? null : l10n.consultTargets(_joinNames(l10n, messageNames)),
      escalationGroups: [
        if (lineNames.isNotEmpty)
          ConsultEscalationGroup(
            urgency: urgency,
            header: header!,
            lines: [
              for (final e in lineNames.entries)
                '${e.key}${l10n.consultTargetsInline(_joinNames(l10n, e.value))}',
            ],
          ),
      ],
      disclaimer: first.disclaimer,
      disclaimerShort: first.disclaimerShort,
      citationUrl: first.citationUrl,
    ));
  }
  return result;
}

String _joinNames(AppLocalizations l10n, List<String> names) =>
    names.join(l10n.consultTargetsSeparator);
