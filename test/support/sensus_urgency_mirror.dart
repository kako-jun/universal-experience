// sensus-core 0.6.2 の `Filter::urgency()` / `urgency_escalation()` を、状況別プリセット（#208）が
// 使う層について書き写したテスト用の入力（#217）。実ブリッジ（Rust）は widget test で使えないので、
// 「実際に何が出るか」を数えるテストが、本物と同じ緊急度の入力で動くようにする。
// 値の出典は sensus の crates/core/src/lib.rs（変更があれば追従する）。

import 'package:universal_experience/services/vision_filter_metadata.dart';
import 'package:universal_experience/src/rust/api/sensus_bridge.dart';

Urgency _urgency(VisionFilter f) => switch (f) {
      VisionFilter_Diplopia() => Urgency.emergency,
      VisionFilter_FlickeringStars() => Urgency.emergency,
      VisionFilter_Hemianopia() => Urgency.emergency,
      VisionFilter_VestibularNeuritis() => Urgency.emergency,
      VisionFilter_Glaucoma() ||
      VisionFilter_TunnelVision() ||
      VisionFilter_MacularDegeneration() ||
      VisionFilter_Cataract() ||
      VisionFilter_Floaters() ||
      VisionFilter_NightBlindness() ||
      VisionFilter_Vertigo() ||
      VisionFilter_Nystagmus() ||
      VisionFilter_Starbursts() ||
      VisionFilter_Metamorphopsia() ||
      VisionFilter_Teichopsia() =>
        Urgency.earlyConsultation,
      _ => Urgency.none,
    };

List<UrgencyEscalation> _escalation(VisionFilter f) => switch (f) {
      VisionFilter_Photophobia() => const [
          UrgencyEscalation(
            urgency: Urgency.earlyConsultation,
            condition:
                'sudden, severe photophobia with eye pain or a headache (e.g. iritis)',
          ),
        ],
      VisionFilter_BppvRotation() => const [
          UrgencyEscalation(
            urgency: Urgency.earlyConsultation,
            condition: 'recurrent or severe episodes',
          ),
        ],
      VisionFilter_DryEye() => const [
          UrgencyEscalation(
            urgency: Urgency.earlyConsultation,
            condition: 'persistent pain or a change in vision',
          ),
        ],
      _ => const [],
    };

/// 緊急度・escalation を sensus の実表と同じ値にする。`tearDown` の
/// `resetHomeScreenFixtures`（または resetVisionFilterMetadataProviders）で戻る。
void installSensusUrgencyMirror() {
  visionFilterUrgencyProvider = _urgency;
  visionFilterUrgencyEscalationProvider = _escalation;
}
