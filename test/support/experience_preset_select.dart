// 体験プリセットのドロップダウン（`ExperiencePresetPicker`、#199）を操作するテスト用ヘルパ。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_experience/ui/widgets/experience_presets.dart';

/// 体験プリセットのドロップダウン（閉じているときのボタン）。
Finder experiencePresetDropdown() => find.descendant(
      of: find.byKey(experiencePresetDropdownKey),
      matching: find.byWidgetPredicate((w) => w is DropdownButton<String>),
    );

/// ドロップダウンを開く（メニューの項目は [experienceCardKey] で見つかる）。
///
/// `pumpAndSettle` は使わない（プレビューの「準備中」の表示など、終わらないアニメーションが
/// 画面にあると返ってこない）。メニューの開閉のアニメーションぶんだけ時計を進める。
Future<void> openExperiencePresetMenu(WidgetTester tester) async {
  await tester.ensureVisible(experiencePresetDropdown());
  await tester.pump();
  await tester.tap(experiencePresetDropdown());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// 開いているメニューを、項目 [experienceId] が見えるまでスクロールする
/// （メニューは 20 行ほどあり、画面が低いと下の項目は組み立てられない）。
Future<void> scrollExperienceCardIntoView(
  WidgetTester tester,
  String experienceId,
) async {
  final card = find.byKey(experienceCardKey(experienceId));
  if (card.evaluate().isNotEmpty) {
    await tester.ensureVisible(card);
    await tester.pump();
    return;
  }
  final scrollable = find
      .ancestor(
        of: find.byWidgetPredicate((w) => w is DropdownMenuItem<String>).first,
        matching: find.byType(Scrollable),
      )
      .first;
  // 項目が上にあるのか下にあるのか分からないので、先頭へ戻してから下へ探す。
  await tester.drag(scrollable, const Offset(0, 100000));
  await tester.pump();
  // 項目は未構築だと finder に何も無いので、見つかるまで少しずつ下へ送る
  // （scrollUntilVisible は最初から要素が 1 つ要る）。
  for (var i = 0; i < 100 && card.evaluate().isEmpty; i++) {
    await tester.drag(scrollable, const Offset(0, -200));
    await tester.pump();
  }
  expect(card, findsOneWidget,
      reason: '項目 $experienceId がメニューにない（スクロールしても見つからなかった）');
  await tester.ensureVisible(card);
  await tester.pump();
}

/// ドロップダウンを開いて、体験プリセット [experienceId] を選ぶ。
Future<void> selectExperiencePreset(
  WidgetTester tester,
  String experienceId,
) async {
  await openExperiencePresetMenu(tester);
  await scrollExperienceCardIntoView(tester, experienceId);
  await tester.tap(find.byKey(experienceCardKey(experienceId)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// 閉じているドロップダウンに出ている文字列（選択中のプリセット名、または「プリセットなし」）。
Finder experiencePresetDropdownText(String text) => find.descendant(
      of: experiencePresetDropdown(),
      matching: find.text(text),
    );
