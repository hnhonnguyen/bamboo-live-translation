#!/usr/bin/env python3
"""Draw the Bamboo Live Translation app icon (1024x1024 PNG)."""
import math
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def rounded_mask(size, radius):
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return m


def main(out_path):
    # Background gradient (deep forest green → jade)
    bg = Image.new("RGB", (S, S), (10, 48, 38))
    px = bg.load()
    for y in range(S):
        t = y / (S - 1)
        c = lerp((9, 44, 37), (18, 92, 66), t)
        for x in range(S):
            # subtle radial highlight top-left
            d = math.hypot(x - 300, y - 260) / S
            k = max(0.0, 1.0 - d * 1.6)
            px[x, y] = lerp(c, (44, 140, 98), k * 0.55)
    bg = bg.convert("RGBA")

    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    # Bamboo stalks: (x_center, width, top_y, bottom_y, color)
    stalks = [
        (340, 86, 250, 830, (214, 244, 196, 255)),
        (512, 104, 150, 830, (236, 252, 214, 255)),
        (684, 86, 320, 830, (190, 236, 172, 255)),
    ]
    for cx, w, top, bottom, color in stalks:
        d.rounded_rectangle([cx - w // 2, top, cx + w // 2, bottom], radius=w // 2, fill=color)
        # segment nodes
        y = top + 92
        i = 0
        while y < bottom - 40:
            # node band (slightly darker green)
            d.rounded_rectangle([cx - w // 2 - 7, y - 9, cx + w // 2 + 7, y + 9], radius=9, fill=(88, 160, 104, 255))
            d.line([cx - w // 2 + 4, y, cx + w // 2 - 4, y], fill=(60, 126, 82, 255), width=4)
            y += 132 + (i % 2) * 18
            i += 1
        # highlight stripe
        d.rounded_rectangle([cx - w // 2 + 16, top + 30, cx - w // 2 + 30, bottom - 60], radius=8, fill=(255, 255, 255, 60))

    # Leaves at the top of the stalks
    def leaf(x, y, length, angle, width, color):
        pts = []
        steps = 24
        for i in range(steps + 1):
            t = i / steps
            w = math.sin(math.pi * t) * width
            px_ = x + math.cos(angle) * length * t - math.sin(angle) * w
            py_ = y + math.sin(angle) * length * t + math.cos(angle) * w
            pts.append((px_, py_))
        for i in range(steps, -1, -1):
            t = i / steps
            w = math.sin(math.pi * t) * width
            px_ = x + math.cos(angle) * length * t + math.sin(angle) * w
            py_ = y + math.sin(angle) * length * t - math.cos(angle) * w
            pts.append((px_, py_))
        d.polygon(pts, fill=color)

    leaf_col = (126, 200, 132, 255)
    leaf_col2 = (158, 222, 150, 255)
    leaf(512, 150, 190, math.radians(-140), 30, leaf_col)
    leaf(512, 150, 170, math.radians(-40), 28, leaf_col2)
    leaf(512, 150, 120, math.radians(-88), 22, leaf_col)
    leaf(340, 250, 150, math.radians(-150), 24, leaf_col2)
    leaf(340, 250, 130, math.radians(-30), 22, leaf_col)
    leaf(684, 320, 140, math.radians(-25), 24, leaf_col)
    leaf(684, 320, 120, math.radians(-150), 22, leaf_col2)

    layer = layer.filter(ImageFilter.GaussianBlur(0.6))
    img = Image.alpha_composite(bg, layer)

    # Sound-wave bars at the bottom (white, rounded) — translation "voice out"
    wave = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wave)
    heights = [46, 92, 132, 78, 168, 110, 66, 120, 84, 52]
    total_w = len(heights) * 34 + (len(heights) - 1) * 16
    x0 = (S - total_w) // 2
    base_y = 902
    for i, h in enumerate(heights):
        x = x0 + i * 50
        wd.rounded_rectangle([x, base_y - h, x + 34, base_y], radius=17, fill=(255, 255, 255, 235))
    img = Image.alpha_composite(img, wave)

    # Rounded corners mask
    mask = rounded_mask(S, 224)
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    out.save(out_path)
    print("wrote", out_path)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "app-icon.png")
