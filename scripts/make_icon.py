#!/usr/bin/env python3
"""Generate the Bamboo Live Translation app icon + in-app logo (Liquid Glass style).

Renders a layered supersampled master at 1024/2048 px with:
- deep emerald glass squircle with mint / teal / lime glows and a crystal rim
- three translucent gradient bamboo stalks with nodes, highlights and leaves
- a luminous voice waveform at the base
Writes app/Resources/AppIcon.icns, icon-256.png, icon-32.png and logo.png.
"""
import math
import os
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "app", "Resources")

S = 1024          # logical icon size
SS = 2            # supersampling factor
N = S * SS        # working canvas
U = float(SS)     # logical -> working coordinate multiplier


def p(v):
    """Scale logical coordinate to working canvas."""
    return v * U


def rgb_array(img):
    return np.asarray(img.convert("RGB"), dtype=np.float32)


def linear_gradient_rgb(size, stops, start, end):
    """Multi-stop linear gradient as float32 RGB array (size x size x 3)."""
    y, x = np.mgrid[0:size, 0:size].astype(np.float32)
    dx, dy = end[0] - start[0], end[1] - start[1]
    denom = dx * dx + dy * dy
    t = np.clip(((x - start[0]) * dx + (y - start[1]) * dy) / denom, 0.0, 1.0)
    out = np.zeros((size, size, 3), dtype=np.float32)
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        seg = (t >= t0) & (t <= t1)
        if not np.any(seg):
            continue
        local = np.clip((t - t0) / max(1e-6, t1 - t0), 0.0, 1.0)
        for k in range(3):
            out[..., k] = np.where(seg, c0[k] + (c1[k] - c0[k]) * local, out[..., k])
    return out


def add_radial(arr, cx, cy, radius, color, strength, power=2.0):
    """Composite a soft radial glow onto float RGB array."""
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    d = np.sqrt((x - cx) ** 2 + (y - cy) ** 2) / radius
    a = np.clip(1.0 - d, 0.0, 1.0) ** power * strength
    a = a[..., None]
    arr[:] = arr * (1.0 - a) + np.array(color, dtype=np.float32) * a


def superellipse_mask(size, exponent=4.7, inset=0.0):
    y, x = np.mgrid[0:size, 0:size].astype(np.float32)
    c = (size - 1) / 2.0
    half = size / 2.0 - inset
    nx = (x - c) / half
    ny = (y - c) / half
    d = (np.abs(nx) ** exponent + np.abs(ny) ** exponent) ** (1.0 / exponent)
    # Smooth 1px falloff for clean antialiasing after downsampling.
    a = np.clip((1.0 - d) * (size * 0.75), 0.0, 1.0)
    return Image.fromarray((a * 255).astype(np.uint8), "L")


def horizontal_stops(stops, t):
    out = np.zeros((len(t), 3), dtype=np.float32)
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        seg = (t >= t0) & (t <= t1)
        local = np.clip((t - t0) / max(1e-6, t1 - t0), 0.0, 1.0)
        for k in range(3):
            out[seg, k] = c0[k] + (c1[k] - c0[k]) * local[seg]
    return out


# ---------------------------------------------------------------------------
# Emblem drawing
# ---------------------------------------------------------------------------

def draw_stalk(layer, cx, width, top, bottom, nodes, stops, highlight=0.42):
    x0 = int(math.floor(p(cx - width / 2 - 6)))
    x1 = int(math.ceil(p(cx + width / 2 + 6)))
    y0 = int(math.floor(p(top)))
    y1 = int(math.ceil(p(bottom)))
    w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0:
        return

    # Capsule mask for the stalk.
    mask = Image.new("L", (w, h), 0)
    md = ImageDraw.Draw(mask)
    left = p(cx - width / 2) - x0
    right = p(cx + width / 2) - x0
    md.rounded_rectangle([left, 0, right, h - 1], radius=(right - left) / 2, fill=255)

    # Horizontal gradient (bright glassy left edge -> bamboo green right edge).
    t = np.linspace(0.0, 1.0, w, dtype=np.float32)
    col = horizontal_stops(stops, t)
    grad = np.tile(col[None, :, :], (h, 1, 1))
    # Subtle vertical shading: slightly darker toward the base, bright top.
    vy = np.linspace(1.04, 0.93, h, dtype=np.float32)[:, None, None]
    grad = np.clip(grad * vy, 0, 255).astype(np.uint8)
    alpha = np.full((h, w), 255, dtype=np.uint8)
    sprite = Image.fromarray(np.dstack([grad, alpha]), "RGBA")

    # Node bands clipped to the stalk.
    overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    od = ImageDraw.Draw(overlay)
    band = p(11)
    for ny in nodes:
        yy = p(ny) - y0
        od.rounded_rectangle([-p(20), yy - band, w + p(20), yy + band], radius=band, fill=(40, 118, 86, 150))
        od.line([(0, yy + band + p(2)), (w, yy + band + p(2))], fill=(255, 255, 255, 115), width=max(1, int(p(2.4))))
    sprite = Image.alpha_composite(sprite, overlay)

    # Glossy highlight strip on the left side.
    gloss = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(gloss)
    gx0 = left + (right - left) * 0.17
    gx1 = left + (right - left) * 0.31
    gd.rounded_rectangle([gx0, h * 0.055, gx1, h * 0.90], radius=max(1, int((gx1 - gx0) / 2)),
                         fill=(255, 255, 255, int(255 * highlight)))
    gloss = gloss.filter(ImageFilter.GaussianBlur(p(1.6)))
    sprite = Image.alpha_composite(sprite, gloss)

    # Clip everything to the capsule.
    a = ImageChops.multiply(sprite.getchannel("A"), mask)
    sprite.putalpha(a)
    layer.alpha_composite(sprite, dest=(x0, y0))


def leaf_polygon(base, angle, length, width, bend, samples=42):
    """Quadratic-Bezier curved leaf polygon (working canvas coords)."""
    bx, by = base
    import math as m
    tip_angle = angle + bend
    p0 = (bx, by)
    p1 = (bx + m.cos(angle) * length * 0.48, by + m.sin(angle) * length * 0.48)
    p2 = (bx + m.cos(tip_angle) * length, by + m.sin(tip_angle) * length)

    centers = []
    tangents = []
    for i in range(samples + 1):
        t = i / samples
        mt = 1 - t
        x = mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0]
        y = mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]
        tx = 2 * mt * (p1[0] - p0[0]) + 2 * t * (p2[0] - p1[0])
        ty = 2 * mt * (p1[1] - p0[1]) + 2 * t * (p2[1] - p1[1])
        length_t = math.hypot(tx, ty) or 1.0
        centers.append((x, y))
        tangents.append((tx / length_t, ty / length_t))

    left_pts, right_pts = [], []
    for i, ((x, y), (tx, ty)) in enumerate(zip(centers, tangents)):
        t = i / samples
        # Width profile: pointed at tip, gently narrowed at base.
        w = width * (math.sin(math.pi * (t ** 0.82)) ** 0.9)
        nx, ny = -ty, tx
        left_pts.append((x + nx * w, y + ny * w))
        right_pts.append((x - nx * w, y - ny * w))
    return left_pts + right_pts[::-1], centers, p0, p2


def draw_leaf(layer, base_logical, angle_deg, length_logical, width_logical, bend_deg,
              col_base, col_tip, vein_color=(64, 138, 88)):
    base = (p(base_logical[0]), p(base_logical[1]))
    angle = math.radians(angle_deg)
    length = p(length_logical)
    width = p(width_logical)
    bend = math.radians(bend_deg)
    poly, centers, p0, p2 = leaf_polygon(base, angle, length, width, bend)
    minx = int(math.floor(min(x for x, _ in poly))) - 2
    maxx = int(math.ceil(max(x for x, _ in poly))) + 2
    miny = int(math.floor(min(y for _, y in poly))) - 2
    maxy = int(math.ceil(max(y for _, y in poly))) + 2
    w, h = maxx - minx, maxy - miny
    if w <= 0 or h <= 0:
        return
    local = [(x - minx, y - miny) for x, y in poly]
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).polygon(local, fill=255)

    # Gradient along the leaf from base -> tip.
    vx, vy = p2[0] - p0[0], p2[1] - p0[1]
    vlen2 = max(1.0, vx * vx + vy * vy)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    t = np.clip(((xx + minx - p0[0]) * vx + (yy + miny - p0[1]) * vy) / vlen2, 0.0, 1.0)
    # Slightly brighter upper half for a glassy catch-light.
    shade = 0.92 + 0.14 * t
    grad = np.zeros((h, w, 4), dtype=np.uint8)
    for k in range(3):
        grad[..., k] = np.clip((col_base[k] + (col_tip[k] - col_base[k]) * t) * shade, 0, 255).astype(np.uint8)
    grad[..., 3] = 255
    sprite = Image.fromarray(grad, "RGBA")
    sprite.putalpha(mask)

    # Midrib vein.
    vein = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    vd = ImageDraw.Draw(vein)
    pts = [(x - minx, y - miny) for x, y in centers[1:-2]]
    if len(pts) > 1:
        vd.line(pts, fill=vein_color + (105,), width=max(1, int(p(2.1))), joint="curve")
    vein = ImageChops.multiply(vein, Image.merge("RGBA", (mask, mask, mask, mask)))
    sprite = Image.alpha_composite(sprite, vein)
    layer.alpha_composite(sprite, dest=(minx, miny))


def draw_wave(layer, glow_layer):
    heights = [58, 112, 166, 206, 164, 108, 56]
    bar_w, gap = 34, 25
    total = len(heights) * bar_w + (len(heights) - 1) * gap
    x = (S - total) / 2
    base_y = 886
    for hgt in heights:
        x0 = int(round(p(x)))
        x1 = int(round(p(x + bar_w)))
        y0 = int(round(p(base_y - hgt)))
        y1 = int(round(p(base_y)))
        w, h = x1 - x0, y1 - y0
        radius = int(p(bar_w / 2))
        mask = Image.new("L", (w, h), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=255)
        # Vertical white -> mint gradient.
        t = np.linspace(0.0, 1.0, h, dtype=np.float32)
        c0 = np.array([252, 255, 252], dtype=np.float32)
        c1 = np.array([166, 244, 210], dtype=np.float32)
        arr = np.zeros((h, w, 4), dtype=np.uint8)
        for k in range(3):
            col = c0[k] * (1 - t) + c1[k] * t
            arr[..., k] = np.broadcast_to(col[:, None], (h, w)).astype(np.uint8)
        arr[..., 3] = np.asarray(mask)
        sprite = Image.fromarray(arr, "RGBA")

        # Glow copy (blurred).
        blurred = sprite.filter(ImageFilter.GaussianBlur(p(9)))
        glow_layer.alpha_composite(blurred, dest=(x0, y0))
        layer.alpha_composite(sprite, dest=(x0, y0))
        x += bar_w + gap


def render_master():
    # --- Glassy emerald background ------------------------------------------------
    img_f = linear_gradient_rgb(
        N,
        [
            (0.0, (16, 108, 92)),
            (0.42, (9, 72, 64)),
            (0.74, (6, 48, 45)),
            (1.0, (3, 27, 27)),
        ],
        (0, 0),
        (N, N),
    )
    add_radial(img_f, p(250), p(170), p(600), (116, 242, 192), 0.56, 2.2)
    add_radial(img_f, p(860), p(360), p(520), (60, 196, 214), 0.32, 2.3)
    add_radial(img_f, p(740), p(900), p(520), (164, 224, 112), 0.18, 2.4)
    add_radial(img_f, p(512), p(560), p(420), (84, 230, 180), 0.17, 2.2)
    for k in range(3):
        img_f[..., k] = np.clip(img_f[..., k], 0, 255)
    base = Image.fromarray(np.dstack([img_f.astype(np.uint8), np.full((N, N), 255, dtype=np.uint8)]), "RGBA")

    # Diagonal glass sheen.
    sheen = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    sd.polygon([(p(0), p(120)), (p(540), p(0)), (p(760), p(0)), (p(0), p(340))],
               fill=(255, 255, 255, 24))
    sheen = sheen.filter(ImageFilter.GaussianBlur(p(26)))
    base = Image.alpha_composite(base, sheen)

    # Dark glass halo disc behind the bamboo (adds depth / refraction).
    halo = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    hd = ImageDraw.Draw(halo)
    hd.rounded_rectangle([p(222), p(138), p(802), p(892)], radius=p(250), fill=(4, 34, 30, 96))
    halo = halo.filter(ImageFilter.GaussianBlur(p(22)))
    base = Image.alpha_composite(base, halo)

    # --- Emblem: bamboo stalks + leaves -------------------------------------------
    leaf_specs = [
        # base, angle, length, width, bend, base colour, tip colour
        ((335, 378), -160, 150, 27, 24, (112, 203, 132), (198, 244, 162)),
        ((340, 376), -20, 142, 26, -22, (104, 196, 128), (188, 240, 154)),
        ((684, 418), -163, 136, 24, 22, (104, 196, 128), (184, 238, 154)),
        ((690, 416), -17, 138, 24, -20, (110, 201, 130), (194, 242, 160)),
        ((500, 230), -148, 178, 30, 27, (122, 212, 138), (214, 250, 172)),
        ((526, 228), -32, 172, 29, -25, (122, 212, 138), (210, 248, 170)),
        ((512, 208), -90, 126, 25, 10, (148, 228, 148), (228, 255, 186)),
    ]
    stalk_specs = [
        # cx, width, top, bottom, nodes, colour stops, highlight
        (335, 106, 368, 806, [480, 610, 740],
         [(0.0, (224, 248, 212)), (0.32, (186, 238, 174)), (0.68, (140, 209, 150)), (1.0, (92, 171, 124))], 0.36),
        (689, 102, 404, 808, [512, 642, 772],
         [(0.0, (216, 244, 204)), (0.32, (174, 230, 166)), (0.68, (128, 198, 145)), (1.0, (84, 161, 119))], 0.34),
        (512, 128, 204, 808, [318, 462, 606, 750],
         [(0.0, (240, 255, 228)), (0.30, (210, 248, 190)), (0.64, (166, 230, 162)), (1.0, (112, 193, 137))], 0.44),
    ]
    # Draw back stalks first, then leaves on top so the bases blend into the caps.
    emblem_stalks = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    draw_stalk(emblem_stalks, *stalk_specs[0])
    draw_stalk(emblem_stalks, *stalk_specs[1])
    draw_stalk(emblem_stalks, *stalk_specs[2])

    # Compose leaves over stalks (so leaf bases blend into the top caps).
    leaves = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    for base_pt, ang, ln, wd, bend, c0, c1 in leaf_specs:
        draw_leaf(leaves, base_pt, ang, ln, wd, bend, c0, c1)
    emblem = Image.alpha_composite(emblem_stalks, leaves)

    # Shadows under bamboo + subsequent wave.
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shadow_alpha = emblem.getchannel("A").filter(ImageFilter.GaussianBlur(p(16)))
    shadow_color = Image.new("RGBA", (N, N), (1, 20, 18, 255))
    shadow_color.putalpha(shadow_alpha.point(lambda v: int(v * 0.46)))
    shadow = ImageChops.offset(shadow_color, int(p(5)), int(p(12)))
    base = Image.alpha_composite(base, shadow)
    base = Image.alpha_composite(base, emblem)

    # --- Luminous voice waveform --------------------------------------------------
    wave = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    draw_wave(wave, glow)
    # Mint glow halos.
    glow_col = Image.new("RGBA", (N, N), (86, 240, 190, 255))
    glow_col.putalpha(glow.getchannel("A").point(lambda v: int(v * 0.58)))
    base = Image.alpha_composite(base, glow_col.filter(ImageFilter.GaussianBlur(p(14))))
    # Subtle dark separation shadow for the bars.
    bar_shadow = Image.new("RGBA", (N, N), (1, 20, 18, 255))
    bar_shadow.putalpha(wave.getchannel("A").filter(ImageFilter.GaussianBlur(p(5))).point(lambda v: int(v * 0.42)))
    bar_shadow = ImageChops.offset(bar_shadow, 0, int(p(5)))
    base = Image.alpha_composite(base, bar_shadow)
    base = Image.alpha_composite(base, wave)

    # --- Glass rim + outer mask ---------------------------------------------------
    outer_mask = superellipse_mask(N, exponent=4.6)
    inner_mask = superellipse_mask(N, exponent=4.6, inset=p(9))
    rim_mask = ImageChops.subtract(outer_mask, inner_mask)
    # Top-left bright rim -> quiet bottom-right.
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    t = np.clip((x + y) / (2.0 * N), 0.0, 1.0)
    rim_alpha = (0.56 * (1 - t) + 0.10) * np.asarray(rim_mask, dtype=np.float32) / 255.0
    rim = np.zeros((N, N, 4), dtype=np.uint8)
    rim[..., 0] = 235
    rim[..., 1] = 255
    rim[..., 2] = 246
    rim[..., 3] = np.clip(rim_alpha * 255, 0, 255).astype(np.uint8)
    base = Image.alpha_composite(base, Image.fromarray(rim, "RGBA"))

    # Small specular glint near top-left rim.
    glint = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gx = p(215)
    gy = p(125)
    ImageDraw.Draw(glint).ellipse([gx, gy, gx + p(230), gy + p(48)], fill=(255, 255, 255, 85))
    glint = glint.filter(ImageFilter.GaussianBlur(p(16)))
    base = Image.alpha_composite(base, glint)

    out = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    out.paste(base, (0, 0), outer_mask)
    return out.resize((S, S), Image.Resampling.LANCZOS)


def resized_square(master, size):
    """High-quality downscale that keeps transparent corners."""
    return master.resize((size, size), Image.Resampling.LANCZOS)


def main():
    master = render_master()
    resources = RES if len(sys.argv) < 2 else sys.argv[1]
    os.makedirs(resources, exist_ok=True)

    master.save(os.path.join(resources, "icon-1024.png"))
    resized_square(master, 256).save(os.path.join(resources, "icon-256.png"))
    resized_square(master, 128).save(os.path.join(resources, "logo.png"))
    resized_square(master, 32).save(os.path.join(resources, "icon-32.png"))

    # Build AppIcon.icns from a full iconset.
    tmp = tempfile.mkdtemp(prefix="bamboo-iconset-")
    iconset = os.path.join(tmp, "AppIcon.iconset")
    os.makedirs(iconset)
    specs = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]
    for name, size in specs:
        resized_square(master, size).save(os.path.join(iconset, name))
    icns_path = os.path.join(resources, "AppIcon.icns")
    try:
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", icns_path], check=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("wrote", resources, "(icon-1024/256/32, logo.png, AppIcon.icns)")


if __name__ == "__main__":
    main()
