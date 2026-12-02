# 状況別の複合プリセット（#208）

> **起案: Opus（2026-12-02、kako-jun 承認済み）。要医学確認。** 層の組み合わせと強度は「その状況・病気で
> 一般的に言われる見え方の要素」を既存フィルタで近似した案で、眼科・神経内科などの専門家による確認は
> まだ受けていない。確認が済むまで、アプリ内の文言は常に「〜の見え方の**一例**」に留める。

**このファイルが 12 件の定義の正本**。実装は `lib/models/situation_presets.dart`（`kSituationPresets`）、
名前・説明・警告の文言は `lib/l10n/app_{ja,en}.arb`（`preset…` / `situation…`）。表を変えるときは
この文書と定義表（と `test/situation_presets_test.dart` の期待）を同じ PR で直す。決定の経緯は
`docs/adr/2026-12-02-situation-composite-presets.md`。

## 位置づけ

プリセットは「**チェックの複合へのショートカット**」。選ぶと層の集合・強度・パラメータが下表どおりに
まとめて置き換わり（`VisionFilterState.selectPresetLayers`）、あとは通常の多選択と同じに触れる。
層・強度・パラメータを 1 つでも変えると「プリセットなし」になり、元の値に戻しても自動では復活しない。診断・検査の代わりではなく、
「このアプリで確認できます」とは書かない。

## 12 件の定義

強度は 0〜1（各フィルタの強度スケールに素直に当てた目安）。「推奨」は sensus の `recommended_strength()`
（記憶を消して導出に戻す）。パラメータは既定値への上書きだけを書く。

| id | 日本語名 | 英語名 | 分類 | 層（強度 / 上書き） | 確度 | 警告・注意 |
|---|---|---|---|---|---|---|
| `migraine_aura` | 片頭痛の前兆 | Migraine Aura | 急な症状 | teichopsia .7 / flickering_stars .5 / photophobia .3 | 高 | 点滅を含む（光過敏性） |
| `night_driving` | 夜の運転 | Night Driving | 日常の場面 | starbursts .6 / contrast_sensitivity .4 / astigmatism .3 / night_blindness .3 | 中 | 運転中・歩行中に使わない |
| `aging_eyes` | 年を重ねた目（70代の一例） | Aging Eyes | 年齢 | presbyopia .6 / cataract .3 / contrast_sensitivity .4 / tritanopia .2 / floaters .2 | 高 | |
| `screen_fatigue` | 長時間の画面作業・寝不足の後 | Screen Fatigue | 日常の場面 | eye_strain .6 / dry_eye .5 / myopia .2 / photophobia .2 | 中 | 一時的。休めば戻る |
| `high_myopia_unaided` | 強度近視の裸眼 | Strong Myopia Without Glasses | 日常の場面 | myopia .8 / astigmatism .3 / floaters .3 | 中〜高 | |
| `vertigo_attack` | めまい発作の最中 | Vertigo Attack | 急な症状 | vertigo 推奨 / nystagmus 推奨・amplitude .3・directionDeg 0（水平） | 高 | 揺れ・回転（酔い）。すぐ解除できること |
| `stroke_warning` | 突然の二重視とめまい（脳幹の脳卒中の警告サイン例） | Sudden Double Vision & Vertigo | 急な症状 | diplopia 推奨・offsetX .05・ghostStrength .5 / vertigo .4 / nystagmus .2 | 中 | 揺れ・回転（酔い）。**突然起きたら迷わず救急（119）へ** |
| `glaucoma_advanced` | 緑内障（進行期の一例） | Advanced Glaucoma | 病気の一例 | glaucoma .7 / contrast_sensitivity .4 / night_blindness .3 | 中〜高 | 両眼で補い合い気づきにくい。当事者への一行あり |
| `amd` | 加齢黄斑変性 | Age-related Macular Degeneration | 病気の一例 | macular_degeneration .6 / metamorphopsia .5 / contrast_sensitivity .4 | 高 | 当事者への一行あり |
| `retinitis_pigmentosa` | 網膜色素変性症 | Retinitis Pigmentosa | 病気の一例 | tunnel_vision .7 / night_blindness .7 / photophobia .4 / contrast_sensitivity .3 | 高 | 当事者への一行あり |
| `diabetic_retinopathy` | 糖尿病網膜症（黄斑浮腫を伴う例） | Diabetic Retinopathy | 病気の一例 | floaters 推奨・density .4 / metamorphopsia .3 / detail_loss 推奨・cellSize 6 / contrast_sensitivity .3 | 中 | 初期は自覚症状がない旨。当事者への一行あり |
| `after_refractive_surgery` | 屈折矯正手術の後 | After Refractive Surgery | 日常の場面 | starbursts .6 / dry_eye .5 / photophobia .3 | 高 | 術後早期。多くは軽くなる。手術を否定しない |

解釈の注記（起案の曖昧さをどう実装したか）:

- `vertigo_attack` の「nystagmus 振れ幅 .3・水平」は**パラメータ**（amplitude .3、directionDeg 0）、強度は推奨値。
  `stroke_warning` の「nystagmus .2」は**強度**（パラメータは既定値）。
- `diplopia` の「ずれ .05・濃さ .5」は offsetX .05（既定値と同じ）・ghostStrength .5（既定値と同じ）。強度は推奨値。
- `diabetic_retinopathy` の floaters 密度 .4 と detail_loss ブロック 6px は**パラメータ**、強度は推奨値。

## 医学的な確度と注意点（要確認）

- **高**: 片頭痛の前兆（閃輝暗点）・加齢による目・加齢黄斑変性・網膜色素変性症・屈折矯正手術後（ハロー・ドライアイ・羞明）は、
  症状の要素が広く知られ、既存フィルタとの対応も素直。
- **中〜高**: 強度近視（乱視・飛蚊症の合併は一般的だが程度は人による）・緑内障（進行期でも見え方は個人差が極めて大きい。
  フィルタは周辺の欠けとコントラスト・暗所の弱さの近似）。
- **中**: 夜の運転（個人差が大きく、眼の状態の表現というより場面の表現）・画面作業後の疲れ（一時的）・糖尿病網膜症
  （病期・出血の位置で全く違う。初期は無症状）・脳卒中の警告サイン（二重視+めまいは**例**で、原因は多様。
  診断を連想させる使い方をしない）。
- 受診喚起はプリセット固有の緊急度を持たず、各層のフィルタの escalation から既存の入口
  （`layerConsultNotice` / `mergeConsultInputs`）で出す。`stroke_warning` の救急案内は専用の警告枠で出すので、
  層側の受診喚起と文言が重なる場合がある。層側の受診喚起は抑制しない（医療上の安全側）。専用枠に「下の受診の案内と同じ内容。迷ったらこちらに従う」旨を添えて主従を示す。
- 聴覚は対象外（sensus の体験の聴覚注記は従来どおり）。

## UI・安全表示

- ドロップダウンは分類の見出し（日常の場面 → 年齢 → 病気の一例 → 急な症状 → めまい・耳の病気）つき。
  `migraine_aura` は「急な症状」にだけ置く（日常と二重に出さない）。
- 選んだあと、調整パネルの先頭（`_SituationPresetHeader`）に名前・説明・警告・「診断や検査の代わりではない」旨・
  （疾患では）当事者への敬意の一行（何が困るか・周りに何ができるか）を出す。警告は点滅=光過敏性、
  揺れ・回転=乗り物酔い、夜の運転=運転中・歩行中に使わない、`stroke_warning`=救急（119）を最初に・強調して。
- 診断ではない旨（と「運転中・歩行中は使わないでください」。全プリセット共通の文言。`night_driving` には専用の警告枠も残す）は「疾患のプリセットを初めて開いた時に 1 回」の案ではなく、**状況別プリセットを選んでいる間は常に**
  調整パネルに出す（1 回きりの永続フラグを持たないぶん、見落としにくい）。About ダイアログにも常設。

## 予備（実装しない）

- `bppv_episode`（bppv_rotation + nystagmus）— 既存の sensus 体験 `bppv` と重なるため見送り。
- `optic_neuritis`（視神経炎: 中心の暗点・色のくすみ・コントラスト低下）。
- `cataract_glare`（白内障のまぶしさ: cataract + photophobia + starbursts）。
