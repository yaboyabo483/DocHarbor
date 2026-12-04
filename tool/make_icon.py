"""DocHarbor 图标生成器。

设计：深靛蓝渐变圆角底（品牌色系）+ 摊开的书（带书签与页内细线）+ 两道波纹点出 "Harbor"。
程序化绘制，改色/改比例重跑即可。

用法：python tool/make_icon.py
依赖：Pillow
产物：
    assets/branding/app_icon.png   1024×1024（README / 商店用）
    assets/branding/app_icon.ico   Windows 多尺寸
    windows/runner/resources/app_icon.ico
    android/app/src/main/res/mipmap-*/ic_launcher.png
    android/app/src/main/res/drawable/ic_launcher_foreground.png
"""

from __future__ import annotations

import os
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SS = 2
S = 1024 * SS
K = SS  # 尺寸系数，写坐标时统一乘它

TOP = (92, 126, 255)
BOTTOM = (32, 42, 116)
PAPER = (255, 255, 255)
RULE = (198, 210, 255)
AMBER = (255, 187, 64)
WAVE = (122, 226, 255)


def px(v: float) -> int:
    return int(round(v * K))


def rounded_mask(size: int, radius: int) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return mask


def gradient(size: int) -> Image.Image:
    img = Image.new("RGBA", (size, size))
    d = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        c = tuple(int(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3))
        d.line([(0, y), (size, y)], fill=c + (255,))
    return img


def page_layer(box: tuple[int, int, int, int], angle: float, *, rules: bool, bookmark: bool) -> Image.Image:
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    x0, y0, x1, y1 = box
    d.rounded_rectangle(box, radius=px(34), fill=PAPER + (255,))

    if rules:
        # 页内细线：让小尺寸下也能读出"这是一页字"
        for i, frac in enumerate((0.30, 0.40, 0.50, 0.60)):
            ly = y0 + (y1 - y0) * frac
            inset = px(42) if i % 2 == 0 else px(58)
            d.rounded_rectangle(
                [x0 + px(34) + (inset - px(42)), ly, x0 + px(34) + px(150), ly + px(9)],
                radius=px(5),
                fill=RULE + (255,),
            )

    if bookmark:
        bx0, bx1 = x0 + px(150), x0 + px(196)
        by0, by1 = y0 + px(8), y0 + px(176)
        d.polygon(
            [
                (bx0, by0),
                (bx1, by0),
                (bx1, by1),
                ((bx0 + bx1) // 2, by1 - px(34)),
                (bx0, by1),
            ],
            fill=AMBER + (255,),
        )

    return layer.rotate(angle, resample=Image.BICUBIC, center=(S // 2, S // 2))


def build() -> Image.Image:
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    mask = rounded_mask(S, px(232))

    bg = gradient(S)
    gloss = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(gloss).ellipse(
        [-px(260), -px(380), px(900), px(600)],
        fill=(255, 255, 255, 20),
    )
    bg = Image.alpha_composite(bg, gloss)
    canvas.paste(bg, (0, 0), mask)

    left = page_layer((px(178), px(296), px(494), px(700)), -5.5, rules=True, bookmark=False)
    right = page_layer((px(530), px(296), px(846), px(700)), 5.5, rules=True, bookmark=True)

    book = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    book = Image.alpha_composite(book, left)
    book = Image.alpha_composite(book, right)

    # 书脊缝隙：两页之间压一条窄的深色带（比一条硬线自然）
    gap = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(gap)
    gd.rounded_rectangle(
        [(S // 2) - px(11), px(322), (S // 2) + px(11), px(664)],
        radius=px(10),
        fill=(24, 32, 92, 150),
    )
    gap = gap.filter(ImageFilter.GaussianBlur(px(6)))
    book = Image.alpha_composite(book, gap)

    # 投影：把书复制一份压成深色，高斯模糊后垫在下面
    alpha = book.split()[3].point(lambda a: int(a * 0.42))
    shadow = Image.composite(
        Image.new("RGBA", (S, S), (14, 18, 52, 255)),
        Image.new("RGBA", (S, S), (0, 0, 0, 0)),
        alpha,
    ).filter(ImageFilter.GaussianBlur(px(26)))
    canvas.alpha_composite(shadow, (0, px(26)))

    canvas = Image.alpha_composite(canvas, book)

    # 波纹：两道，越往下越淡；贴着书底，别飘太远
    wave = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wave)
    wd.arc(
        [px(206), px(726), px(818), px(892)],
        start=16,
        end=164,
        fill=WAVE + (225,),
        width=px(20),
    )
    wd.arc(
        [px(300), px(800), px(724), px(940)],
        start=20,
        end=160,
        fill=WAVE + (130,),
        width=px(14),
    )
    wave = wave.filter(ImageFilter.GaussianBlur(px(1.1)))
    canvas = Image.alpha_composite(canvas, wave)

    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(canvas, (0, 0), mask)
    return out.resize((1024, 1024), Image.LANCZOS)


def save_all(icon: Image.Image) -> None:
    branding = os.path.join(ROOT, "assets", "branding")
    os.makedirs(branding, exist_ok=True)
    icon.save(os.path.join(branding, "app_icon.png"), "PNG")
    print("wrote assets/branding/app_icon.png")

    ico_sizes = [(s, s) for s in (16, 24, 32, 48, 64, 128, 256)]
    icon.save(os.path.join(branding, "app_icon.ico"), format="ICO", sizes=ico_sizes)
    print("wrote assets/branding/app_icon.ico")

    win_ico = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
    if os.path.isdir(os.path.dirname(win_ico)):
        icon.save(win_ico, format="ICO", sizes=ico_sizes)
        print("wrote windows/runner/resources/app_icon.ico")

    mipmaps = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    res = os.path.join(ROOT, "android", "app", "src", "main", "res")
    if os.path.isdir(res):
        for folder, size in mipmaps.items():
            dst_dir = os.path.join(res, folder)
            os.makedirs(dst_dir, exist_ok=True)
            path = os.path.join(dst_dir, "ic_launcher.png")
            icon.resize((size, size), Image.LANCZOS).save(path, "PNG")
            print("wrote", os.path.relpath(path, ROOT))

        # Android 12+ 自适应图标前景：内容缩到安全区，背景交给品牌色
        fg = Image.new("RGBA", (108, 108), (0, 0, 0, 0))
        inner = icon.resize((76, 76), Image.LANCZOS)
        fg.paste(inner, (16, 16), inner)
        fg_path = os.path.join(res, "drawable", "ic_launcher_foreground.png")
        os.makedirs(os.path.dirname(fg_path), exist_ok=True)
        fg.resize((432, 432), Image.LANCZOS).save(fg_path, "PNG")
        print("wrote", os.path.relpath(fg_path, ROOT))


def main() -> int:
    icon = build()
    save_all(icon)
    return 0


if __name__ == "__main__":
    sys.exit(main())
