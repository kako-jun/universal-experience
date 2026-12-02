# ADR: プリセットを「状況別の複合プリセット」に作り直す（定義表 + 複数層の選択）

- **決定日**: 2026-12-02（Issue #208。kako-jun 承認済みの 12 件）
- **記録日**: 2026-12-02（ADR 化）
- **ステータス**: Accepted（医学的な妥当性は未確認。`docs/situation-presets.md` の「要医学確認」参照）

## 文脈（問題）

体験プリセットは sensus の `Experience`（meniere / bppv / vestibular_neuritis / labyrinthitis）で、各々が視覚フィルタ高々
1 つ。「めまいのチェックを 1 つ付けるだけでほぼ役に立っていない。もっといろんなチェック状態の複合へのショートカット
だと思っていた」（kako-jun）。#199 の ADR は「プリセットは入口・件数は固定しない」までを決めていた。

## 決定

1. **Dart 側だけに「状況別プリセット」の定義表**（`lib/models/situation_presets.dart`、12 件）を置く。各層は
   カタログ id・強度（null は推奨）・パラメータの上書きを持つ。sensus（Rust）は変えない。
2. **`VisionFilterState.selectPresetLayers(presetId, specs)`** を足す。層全体を置き換え、強度は spec の値（null なら記憶を
   消して推奨へ）、パラメータは既定値+上書き。既存の `selectPreset`（sensus の 1 層体験）はその 1 層版になる。
3. **選択の解除条件を一般化**: 層の集合（キー = 別名 id ?? カタログ id）がプリセットの層と一致しなくなったら外す。
   強度・パラメータを変えたら外す（従来どおり）。戻しても復活しない。
4. **永続化**: スナップショットの `presetId` は層が複数でも持つ。復元時は `restore` が、状況別プリセットなら
   層の集合・強度・パラメータが定義表と一致するときだけ選択として戻す（不一致・未知 id は advanced の層として戻す）。
   sensus の体験は従来どおり（層 1 つ + `isValidExperiencePreset`）。
5. **UI**: ドロップダウンを分類の見出しつきにする（日常の場面 / 年齢 / 病気の一例 / 急な症状 / めまい・耳の病気）。
   選択後の調整パネル先頭に説明・警告・診断ではない旨・当事者への一行を出す。名前に「一例」を入れ、「確認できます」とは書かない。
6. **既存の sensus 体験 4 件は残す**（分類「めまい・耳の病気」）。理由: 聴覚症状の注記と体験としての緊急度
   （`Experience.urgency`）を持つ疾患別の入口で、状況別の `vertigo_attack`（発作中の見え方）・`stroke_warning` とは
   目的が違い、重複ではないため。統合すると聴覚注記と緊急度の表示先を失う。
7. 定義（表・医学的な確度・予備候補）の正本は `docs/situation-presets.md`。

## 代替案

- **sensus（Rust）に複合 Experience を足す**: 起案の差し替えが Rust 側の変更・FFI 再生成を伴い重い。要医学確認の
  案を試行錯誤するには Dart の定義表が速い。確定後に sensus へ移す余地は残る。
- **sensus の体験 4 件を廃止して複合に統合**: 聴覚注記・緊急度を失う（上記 6）。
- **「初めて疾患プリセットを開いた時に 1 回」の確認ダイアログ**: 永続フラグが要り、見落としと再表示の判断が増える。
  選んでいる間は常時インライン表示にした方が簡素で見落としにくい。

## 根拠・トレードオフ

- 色覚排他・上限 5 層・パラメータの範囲は `test/situation_presets_test.dart` が定義表の全件で保証する。
- 強度の記憶（`strengthByKey`）はキー単位なので、プリセットを選ぶと同じフィルタの利用者の調整は上書きされる
  （従来の `selectPreset` と同じ「常に代表的な程度で体験してもらう」方針）。
- `stroke_warning` の救急案内は専用の警告枠で、層側の受診喚起と文言が重なりうる（実機で未確認）。
- ドロップダウンは 21 行ほどあり、`menuMaxHeight` の上限を外して画面の高さまで使う。

## 関連 Issue・PR・docs

- Issue #208、#199（`2026-09-30-home-screen-unified-list-and-three-columns.md`）、#60/#65/#117
  （`2026-09-30-multi-select-filter-state-model.md`）、`docs/situation-presets.md`、`docs/sensus-integration.md`（#76）。
