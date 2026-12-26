import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/sample_catalog.dart';
import '../../rendering/image_fit.dart';
import '../../services/app_shortcuts.dart';
import '../../services/clipboard_image_reader.dart';
import '../../services/image_source_state.dart';
import '../../services/settings_service.dart'
    show dismissWelcomeBannerOnUserChange, welcomeBannerDismisserOf;
import '../../services/vision_filter_state.dart';

/// Opens the OS file picker restricted to common image types and returns the
/// picked [XFile], or `null` if the user cancelled (#78).
///
/// Seam for widget tests (mirrors `before_after_view.dart`'s
/// `previewSourceImageLoader` pattern): production uses
/// [_defaultPickImageFile], which calls the real `file_selector` plugin
/// (platform channel — not available in plain `flutter test`). Returns the
/// [XFile] itself (not its bytes) so [loadUserImageFile] can check
/// [XFile.length] **before** reading the file body (#78).
typedef ImageFilePicker = Future<XFile?> Function();

@visibleForTesting
ImageFilePicker pickImageFile = _defaultPickImageFile;

Future<XFile?> _defaultPickImageFile() {
  const typeGroup = XTypeGroup(
    label: 'images',
    extensions: kUserImageFileExtensions,
  );
  return openFile(acceptedTypeGroups: [typeGroup]);
}

/// Maximum accepted user image file size (#78), checked via
/// [XFile.length] **before** [loadUserImageFile] reads the file body — an
/// oversized file is rejected without ever loading its bytes into memory.
const int kMaxUserImageFileBytes = 50 * 1024 * 1024; // 50MB

/// Thrown by [loadUserImageFile] when a file's reported length exceeds
/// [kMaxUserImageFileBytes] (#78). A distinct type (rather than
/// a plain [StateError]) so the catch block can show a size-specific
/// SnackBar (`imageSourceFileTooLarge`) instead of the generic
/// `imageSourcePickFailed` one — a 200MB RAW file and a corrupt PNG are
/// different problems with different fixes for the person picking the file.
class UserImageTooLargeException implements Exception {
  const UserImageTooLargeException(this.bytes);

  /// The file's reported length in bytes (always `> kMaxUserImageFileBytes`).
  final int bytes;

  @override
  String toString() =>
      'UserImageTooLargeException: $bytes bytes (max $kMaxUserImageFileBytes)';
}

/// Reads and decodes [file] into a [ui.Image] and hands it to
/// `ImageSourceState.setUserImage` — which takes ownership of it (disposes
/// the previous user image, #58/#85 discipline). Shared by
/// [ImageSourcePicker]'s pick button, its drag-and-drop target, and the
/// first-run welcome banner's "try it with your photo" action
/// (`lib/ui/widgets/welcome_banner.dart`) — every entry point that ends with
/// an [XFile] goes through this one function.
///
/// Rejects (without reading the file body) anything larger
/// than [kMaxUserImageFileBytes], and decodes via [decodeUserImageBytes]
/// (downscales during decode so no dimension exceeds
/// [kUserImageMaxDimension]).
///
/// The size check, the read, and the decode all run inside
/// **one** try/catch — any failure along the way (oversized file, unreadable
/// file, corrupt/unsupported image data) is reported via
/// [FlutterError.reportError] (same convention as `before_after_view.dart`'s
/// generator/renderer errors) and, only if [context] is still mounted,
/// surfaced with a SnackBar — [UserImageTooLargeException] gets the
/// size-specific `imageSourceFileTooLarge` message, any
/// other failure gets the generic `imageSourcePickFailed`. `ImageSourceState`
/// is left untouched on any failure.
///
/// Returns `true` on success, `false` on failure — the welcome banner
/// (`lib/ui/widgets/welcome_banner.dart`) uses this to decide whether its
/// "try it with your photo" action should dismiss itself
/// (only on an actual successful load, never on cancel/failure).
Future<bool> loadUserImageFile(BuildContext context, XFile file) async {
  final imageSourceState = context.read<ImageSourceState>();
  final dismissBanner = welcomeBannerDismisserOf(context);
  ui.Image decoded;
  try {
    final length = await file.length();
    if (length > kMaxUserImageFileBytes) {
      throw UserImageTooLargeException(length);
    }
    final bytes = await file.readAsBytes();
    decoded = await decodeUserImageBytes(bytes);
  } catch (e, st) {
    _reportUserImageError(e, st);
    if (!context.mounted) return false;
    final l10n = AppLocalizations.of(context)!;
    _showUserImageFailure(
      context,
      e is UserImageTooLargeException
          ? l10n
              .imageSourceFileTooLarge(kMaxUserImageFileBytes ~/ (1024 * 1024))
          : l10n.imageSourcePickFailed,
    );
    return false;
  }
  imageSourceState.setUserImage(decoded);
  dismissBanner();
  return true;
}

/// Reports [error] via [FlutterError.reportError] (same convention as
/// `before_after_view.dart`). Shared by every user-image entry point
/// ([loadUserImageFile], [pasteUserImageFromClipboard]).
void _reportUserImageError(Object error, StackTrace stack) {
  FlutterError.reportError(FlutterErrorDetails(
    exception: error,
    stack: stack,
    library: 'image_source_picker',
  ));
}

/// Shows [message] in a SnackBar. The caller checks `context.mounted` first
/// (after the async gap), so [context] is never used across it here.
void _showUserImageFailure(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Thrown by [pasteUserImageFromClipboard] when the clipboard holds no image
/// (#97) — the most common failure for a paste (text copied, or nothing),
/// so it gets its own SnackBar (`imageSourcePasteNoImage`) telling the
/// person to copy an image first.
class ClipboardHasNoImageException implements Exception {
  const ClipboardHasNoImageException();

  @override
  String toString() => 'ClipboardHasNoImageException';
}

/// Thrown by [pasteUserImageFromClipboard] when the clipboard image's bytes
/// can't be decoded (#97) — an image format Flutter's codec doesn't read.
class ClipboardImageUnsupportedException implements Exception {
  const ClipboardImageUnsupportedException(this.cause);

  final Object cause;

  @override
  String toString() => 'ClipboardImageUnsupportedException: $cause';
}

/// Thrown by [pasteUserImageFromClipboard] when the clipboard holds only files
/// or folders with no readable image in them (#97, e.g. a HEIC or a folder
/// copied in Finder) —
/// "no image on the clipboard" would be untrue, so it gets its own SnackBar
/// (`imageSourcePasteUnsupportedFile`).
class ClipboardFileUnsupportedException implements Exception {
  const ClipboardFileUnsupportedException();

  @override
  String toString() => 'ClipboardFileUnsupportedException';
}

/// How long [pasteUserImageFromClipboard] waits for [clipboardImageReader] (#97).
/// A clipboard owner that never answers (a hung app on X11, say) would
/// otherwise leave the in-flight guard set forever. 30s (not shorter) so a
/// permission prompt that blocks the read synchronously isn't cut off. A timeout is reported like
/// any read failure (`imageSourcePasteFailed`). Mutable only for tests.
Duration clipboardReadTimeout = const Duration(seconds: 30);

/// Pastes the clipboard's image as the preview's user image (#97, Cmd/Ctrl+V
/// and the "Paste" button). Goes through the **same** decode + hand-over
/// path as [loadUserImageFile] — [decodeUserImageBytes] (downscales during
/// decode, so a 8K screenshot is bounded to [kUserImageMaxDimension]) →
/// `ImageSourceState.setUserImage` — so the single source of truth is
/// unchanged; only the byte source differs ([clipboardImageReader], a test
/// seam). Nothing is written to disk or sent anywhere.
///
/// Failures never touch `ImageSourceState` and are reported via
/// [FlutterError.reportError] + a SnackBar (only if [context] is still
/// mounted): no image on the clipboard ([ClipboardHasNoImageException],
/// `imageSourcePasteNoImage`), more than [kMaxUserImageFileBytes] of image
/// data ([UserImageTooLargeException], `imageSourcePasteTooLarge` — checked
/// before decoding), bytes the codec can't read
/// ([ClipboardImageUnsupportedException], `imageSourcePasteUnsupported`), or
/// the clipboard read itself failing or taking longer than
/// [clipboardReadTimeout] (`imageSourcePasteFailed`), or only files/folders with no
/// readable image being copied ([ClipboardFileUnsupportedException],
/// `imageSourcePasteUnsupportedFile`).
///
/// If the clipboard holds an image **file** (copied in a file manager) the
/// file goes through [loadUserImageFile] instead — the byte-level check above
/// applies to image data only. A second call while one is still running is
/// ignored (returns `false`), so key repeat and double clicks don't stack up.
///
/// Returns `true` on success, `false` on failure (or when ignored).
Future<bool> pasteUserImageFromClipboard(BuildContext context) async {
  // 実行中の再入は無視する（キーリピート・ボタンの二度押しで、読み取りと
  // デコードが重なって走るのを防ぐ）。例外でも必ず解除する。
  if (_pasteInFlight) return false;
  _pasteInFlight = true;
  try {
    return await _pasteUserImageFromClipboard(context);
  } finally {
    _pasteInFlight = false;
  }
}

bool _pasteInFlight = false;

Future<bool> _pasteUserImageFromClipboard(BuildContext context) async {
  final imageSourceState = context.read<ImageSourceState>();
  final dismissBanner = welcomeBannerDismisserOf(context);
  ui.Image decoded;
  try {
    final content =
        await clipboardImageReader.read().timeout(clipboardReadTimeout);
    if (content is ClipboardImageFile) {
      // ファイルをコピーした場合（#97）: 選択・ドロップと同じ経路（サイズの
      // 事前判定・縮小デコード・失敗の SnackBar は loadUserImageFile が持つ）。
      if (!context.mounted) return false;
      return await loadUserImageFile(context, XFile(content.path));
    }
    if (content is ClipboardUnsupportedFiles) {
      throw const ClipboardFileUnsupportedException();
    }
    if (content is! ClipboardImageData || content.bytes.isEmpty) {
      throw const ClipboardHasNoImageException();
    }
    final bytes = content.bytes;
    if (bytes.length > kMaxUserImageFileBytes) {
      throw UserImageTooLargeException(bytes.length);
    }
    try {
      decoded = await decodeUserImageBytes(bytes);
    } catch (e) {
      throw ClipboardImageUnsupportedException(e);
    }
  } catch (e, st) {
    _reportUserImageError(e, st);
    if (!context.mounted) return false;
    final l10n = AppLocalizations.of(context)!;
    _showUserImageFailure(
      context,
      switch (e) {
        ClipboardHasNoImageException() => l10n.imageSourcePasteNoImage,
        UserImageTooLargeException() => l10n.imageSourcePasteTooLarge(
            kMaxUserImageFileBytes ~/ (1024 * 1024),
          ),
        ClipboardImageUnsupportedException() =>
          l10n.imageSourcePasteUnsupported,
        ClipboardFileUnsupportedException() =>
          l10n.imageSourcePasteUnsupportedFile,
        _ => l10n.imageSourcePasteFailed,
      },
    );
    return false;
  }
  imageSourceState.setUserImage(decoded);
  dismissBanner();
  return true;
}

/// Opens the file picker and loads the result via [loadUserImageFile]
/// (#78). Returns `false` (without touching `ImageSourceState`) if the user
/// cancels the picker; otherwise returns [loadUserImageFile]'s result.
Future<bool> pickAndLoadUserImage(BuildContext context) async {
  final file = await pickImageFile();
  if (file == null) return false;
  if (!context.mounted) return false;
  return loadUserImageFile(context, file);
}

/// Drag-and-drop target for [child] + sample-picker chips + "choose a photo"
/// and "paste" buttons (#78, #97).
///
/// Wraps [child] (the `BeforeAfterView` preview) in a `desktop_drop`
/// [DropTarget] so dropping an image file anywhere over the preview loads
/// it — the sample chips and the "choose a photo…" button sit right below it
/// (#72: the preview comes first so it stays in the first viewport).
/// Reads and writes only `ImageSourceState` (the single source of truth for
/// which image is shown, #78) and `VisionFilterState` (to resolve the
/// current filter's recommended sample for the chips/"back to recommended"
/// button); it never touches `BeforeAfterView` internals directly.
///
/// Images are decoded in memory only ([decodeUserImageBytes]) — never
/// written to disk, never sent anywhere (#78).
class ImageSourcePicker extends StatefulWidget {
  const ImageSourcePicker({super.key, required this.child});

  final Widget child;

  @override
  State<ImageSourcePicker> createState() => _ImageSourcePickerState();
}

class _ImageSourcePickerState extends State<ImageSourcePicker> {
  bool _dragging = false;

  Future<void> _handleDrop(DropDoneDetails details) async {
    if (details.files.isEmpty) return;
    // 複数ファイルが同時にドロップされても最初の 1 枚だけを使う（#78:
    // ユーザー画像は常に 1 枚）。残りは黙って無視する。
    if (!mounted) return;
    await loadUserImageFile(context, details.files.first);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Consumer2<ImageSourceState, VisionFilterState>(
      builder: (context, imageSourceState, visionState, _) {
        final recommendedId =
            recommendedSampleIdForFilter(visionState.focusedId);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _previewWithOptionalDropTarget(theme),
            const SizedBox(height: 12),
            // サンプル画像の切替はプレビューに隣接させ、その下に置く（#72）。
            _buildControls(l10n, theme, imageSourceState, recommendedId),
          ],
        );
      },
    );
  }

  /// Android uses the system picker; a desktop drag target and its hint have
  /// no touch equivalent, so keep that affordance off mobile.
  Widget _previewWithOptionalDropTarget(ThemeData theme) {
    final preview = AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        border: Border.all(
          color: theme.colorScheme.primary.withAlpha(_dragging ? 255 : 0),
          width: 2,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: widget.child,
    );
    // プレビューは読み上げのノードとして区切る（#194）: 区切らないと、下の操作側の
    // 文言（「プレビュー画像」「または画像をドロップ」など）まで、画像の代替テキストと
    // 同じノードにまとめられてしまう。ペイン見出しはプレビューの内側にあるので、
    // 代替テキストと同じノードに読まれるのは従来どおり。
    final bounded = Semantics(container: true, child: preview);
    if (Platform.isAndroid) return bounded;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() => _dragging = false);
        unawaited(_handleDrop(details));
      },
      child: bounded,
    );
  }

  Widget _buildControls(
    AppLocalizations l10n,
    ThemeData theme,
    ImageSourceState imageSourceState,
    String recommendedId,
  ) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Text(l10n.imageSourceSectionLabel, style: theme.textTheme.labelLarge),
        for (final entry in kSampleCatalog)
          ChoiceChip(
            label: Text(sampleImageName(l10n, entry.id)),
            selected: !imageSourceState.isUsingUserImage &&
                imageSourceState.selectedSampleId == entry.id,
            onSelected: (_) {
              imageSourceState.selectSample(entry.id);
              dismissWelcomeBannerOnUserChange(context);
            },
          ),
        if (imageSourceState.hasUserImage) ...[
          ChoiceChip(
            label: Text(l10n.imageSourceYourPhotoChipLabel),
            selected: imageSourceState.isUsingUserImage,
            onSelected: (_) {
              imageSourceState.useLoadedUserImage();
              dismissWelcomeBannerOnUserChange(context);
            },
          ),
          // 読み込んだユーザー画像を閉じる UI。
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: l10n.imageSourceClosePhotoTooltip,
            onPressed: () {
              imageSourceState.clearUserImage(recommendedId);
              dismissWelcomeBannerOnUserChange(context);
            },
          ),
        ],
        OutlinedButton.icon(
          onPressed: () => pickAndLoadUserImage(context),
          icon: const Icon(Icons.photo_outlined, size: 18),
          label: Text(l10n.imageSourcePickButton),
        ),
        if (!Platform.isAndroid)
          Tooltip(
            message: l10n.imageSourcePasteTooltip(pasteShortcutLabel()),
            child: OutlinedButton.icon(
              onPressed: () => pasteUserImageFromClipboard(context),
              icon: const Icon(Icons.content_paste, size: 18),
              label: Text(l10n.imageSourcePasteButton),
            ),
          ),
        if (!Platform.isAndroid)
          Text(
            l10n.imageSourceDropHint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        if (!imageSourceState.isFollowingRecommended)
          TextButton(
            onPressed: () {
              imageSourceState.resetToRecommended(recommendedId);
              dismissWelcomeBannerOnUserChange(context);
            },
            child: Text(l10n.imageSourceResetToRecommended),
          ),
      ],
    );
  }
}
