# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow"]
# ///
"""アプリアイコン（#174）を原画から書き出す。

    uv run --with pillow python3 tools/gen_app_icon.py

入力: assets/icon/app_icon_source.png（1024x1024。生成コードは app_icon_source_gen.py）
出力（毎回ゼロから全部作り直す）:
  - windows/runner/resources/app_icon.ico（16/24/32/48/64/128/256）
  - macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{16..1024}.png
    （スクイークル形・四辺に 10% の余白・外は透過。Apple のアイコングリッド）
  - assets/tray/tray_icon.png（64x64 RGBA）と tray_icon.ico（16/20/24/32/40/48）
    （#224。アプリアイコンと同じ絵。原画を縮小のみ・全面・角丸なし・トリミングなし）
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets/icon/app_icon_source.png"
ICO = ROOT / "windows/runner/resources/app_icon.ico"
TRAY_PNG = ROOT / "assets/tray/tray_icon.png"
TRAY_ICO = ROOT / "assets/tray/tray_icon.ico"
MAC = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
ICO_SIZES = [16, 24, 32, 48, 64, 128, 256]
MAC_SIZES = [16, 32, 64, 128, 256, 512, 1024]
TRAY_ICO_SIZES = [16, 20, 24, 32, 40, 48]
TRAY_PNG_SIZE = 64
SS = 4  # マスクの超解像倍率


def squircle_mask(size: int, n: float = 5.0) -> Image.Image:
    """超楕円 |x|^n+|y|^n=1 のマスク（size x size）。多角形を超解像で塗って縮小。"""
    big = size * SS
    c = big / 2
    pts = []
    for k in range(720):
        t = 2 * math.pi * k / 720
        ct, st = math.cos(t), math.sin(t)
        x = math.copysign(abs(ct) ** (2 / n), ct)
        y = math.copysign(abs(st) ** (2 / n), st)
        pts.append((c + x * c, c + y * c))
    m = Image.new("L", (big, big), 0)
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return m.resize((size, size), Image.LANCZOS)


def mac_master(src: Image.Image) -> Image.Image:
    """1024 キャンバス。中央 824px のスクイークルに原画を入れ、外は透過。"""
    body = 824
    art = src.convert("RGB").resize((body, body), Image.LANCZOS).convert("RGBA")
    art.putalpha(squircle_mask(body))
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    canvas.paste(art, ((1024 - body) // 2,) * 2, art)
    return canvas


def main() -> None:
    src = Image.open(SRC)
    assert src.size == (1024, 1024), src.size
    master = mac_master(src)
    for s in MAC_SIZES:
        master.resize((s, s), Image.LANCZOS).save(MAC / f"app_icon_{s}.png")
    # Windows: 角丸なし・全面（OS 側が形を決める）。各サイズを個別に縮小して格納
    imgs = [src.convert("RGBA").resize((s, s), Image.LANCZOS) for s in ICO_SIZES]
    imgs[-1].save(ICO, format="ICO", sizes=[(s, s) for s in ICO_SIZES], append_images=imgs[:-1])
    # トレイ（#224）: 原画をそのまま縮小のみ。Windows ICO と同じ全面扱い
    src_rgba = src.convert("RGBA")
    src_rgba.resize((TRAY_PNG_SIZE,) * 2, Image.LANCZOS).save(TRAY_PNG)
    timgs = [src_rgba.resize((s, s), Image.LANCZOS) for s in TRAY_ICO_SIZES]
    timgs[-1].save(TRAY_ICO, format="ICO", sizes=[(s, s) for s in TRAY_ICO_SIZES], append_images=timgs[:-1])
    print("done")


if __name__ == "__main__":
    main()
