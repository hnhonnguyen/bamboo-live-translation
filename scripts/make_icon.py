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

def draw_culm(layer, cx, width, top, bottom, nodes, stops, highlight=0.42):
    """Draw one continuous tapered bamboo culm with softly raised node rings."""
    pad = 10.0
    x0 = int(math.floor(p(cx - width / 2 - pad)))
    x1 = int(math.ceil(p(cx + width / 2 + pad)))
    y0 = int(math.floor(p(top - pad)))
    y1 = int(math.ceil(p(bottom + pad)))
    w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0:
        return

    xs, ys = np.meshgrid(
        np.arange(x0, x1, dtype=np.float32) + 0.5,
        np.arange(y0, y1, dtype=np.float32) + 0.5,
    )
    lx = xs / U
    ly = ys / U

    def culm_width(y):
        t = max(0.0, min(1.0, (y - top) / max(1.0, bottom - top)))
        return width * (0.84 + 0.16 * t)

    t = np.clip((ly - top) / max(1.0, bottom - top), 0.0, 1.0)
    hw = width * (0.84 + 0.16 * t) / 2.0

    # Bamboo culms end flat with only a small bevel — never pill/capsule-rounded ends.
    r_top = width * 0.15
    dy_top = ly - top
    m_top = (dy_top >= 0) & (dy_top < r_top)
    inset_top = r_top - np.sqrt(np.clip(r_top * r_top - (r_top - dy_top) ** 2, 0.0, None))
    hw = np.where(m_top, hw - inset_top, hw)
    r_bot = width * 0.13
    dy_bot = ly - (bottom - r_bot)
    m_bot = (dy_bot >= 0) & (dy_bot < r_bot)
    inset_bot = r_bot - np.sqrt(np.clip(r_bot * r_bot - dy_bot ** 2, 0.0, None))
    hw = np.where(m_bot, hw - inset_bot, hw)

    # Subtle pinch at each node joint makes the culm read as segmented bamboo.
    pinch = np.ones_like(ly)
    for ny in nodes:
        pinch *= 1.0 - 0.07 * np.exp(-((ly - ny) / 7.0) ** 2)
    hw = hw * pinch
    dist = hw - np.abs(lx - cx)
    mask_f = np.clip(dist * U + 0.5, 0.0, 1.0)
    if float(mask_f.max()) <= 0.0:
        return

    # Horizontal cylindrical gradient.
    tx = np.clip((np.arange(w, dtype=np.float32) + x0 + 0.5 - p(cx - width / 2)) / p(width), 0.0, 1.0)
    col = horizontal_stops(stops, tx)
    grad = np.tile(col[None, :, :], (h, 1, 1))

    # Vertical shading + gentle dips at node joints (bulging internodes).
    shade = np.linspace(1.035, 0.94, h, dtype=np.float32)
    for ny in nodes:
        d = ly[:, 0] - ny
        shade *= 1.0 - 0.12 * np.exp(-(d / 8.5) ** 2)
    grad = np.clip(grad * shade[:, None, None], 0, 255)

    # Glossy highlight strip along the left side.
    gx0, gx1 = cx - width * 0.30, cx - width * 0.13
    inside = np.clip((lx - gx0) * U + 0.5, 0.0, 1.0) * np.clip((gx1 - lx) * U + 0.5, 0.0, 1.0)
    ga = (inside * mask_f * highlight)[..., None]
    grad = grad * (1.0 - ga) + 255.0 * ga

    arr = np.zeros((h, w, 4), dtype=np.uint8)
    arr[..., :3] = np.clip(grad, 0, 255).astype(np.uint8)
    arr[..., 3] = np.clip(mask_f * 255.0, 0, 255).astype(np.uint8)
    layer.alpha_composite(Image.fromarray(arr, "RGBA"), dest=(x0, y0))

    # Node rings: thin, slightly raised joints with a pale ridge underneath.
    for ny in nodes:
        rw = culm_width(ny) * 0.94 + 7.0
        rh = 11.5
        nx0 = int(math.floor(p(cx - rw / 2)))
        nx1 = int(math.ceil(p(cx + rw / 2)))
        ny0 = int(math.floor(p(ny - rh / 2)))
        ny1 = int(math.ceil(p(ny + rh / 2)))
        nw, nh = nx1 - nx0, ny1 - ny0
        if nw <= 0 or nh <= 0:
            continue
        mask = Image.new("L", (nw, nh), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, nw - 1, nh - 1], radius=nh / 2, fill=255)
        tt = np.linspace(0.0, 1.0, nw, dtype=np.float32)
        c_left = np.array([112, 184, 126], dtype=np.float32)
        c_mid = np.array([62, 138, 98], dtype=np.float32)
        c_right = np.array([34, 96, 72], dtype=np.float32)
        n_arr = np.zeros((nh, nw, 4), dtype=np.uint8)
        for k in range(3):
            c = np.where(tt < 0.42, c_left[k] + (c_mid[k] - c_left[k]) * (tt / 0.42),
                         c_mid[k] + (c_right[k] - c_mid[k]) * ((tt - 0.42) / 0.58))
            n_arr[..., k] = np.broadcast_to(c[None, :], (nh, nw)).astype(np.uint8)
        n_arr[..., 3] = 255
        ring = Image.fromarray(n_arr, "RGBA")
        ring.putalpha(mask)
        layer.alpha_composite(ring, dest=(nx0, ny0))

        # subtle dark groove above the joint + pale ridge below it
        groove = Image.new("RGBA", (nw, max(1, int(p(2.4)))), (22, 72, 54, 120))
        layer.alpha_composite(groove, dest=(nx0, ny0 - int(p(1.2))))
        ridge_h = max(2, int(p(2.3)))
        ridge = Image.new("RGBA", (nw, ridge_h), (230, 252, 214, 140))
        ridge_mask = Image.new("L", (nw, ridge_h), 0)
        ImageDraw.Draw(ridge_mask).rounded_rectangle([0, 0, nw - 1, ridge_h - 1], radius=ridge_h / 2, fill=255)
        ridge.putalpha(ridge_mask)
        layer.alpha_composite(ridge, dest=(nx0, ny1 - ridge_h + 1))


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
        w = width * (math.sin(math.pi * (t ** 0.88)) ** 1.0)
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


def draw_twig(layer, p0, p1, p2, width_logical, color=(58, 138, 94)):
    """Thin curved bamboo branch (quadratic Bezier) with a soft highlight."""
    pts = []
    import math as m
    for i in range(25):
        t = i / 24.0
        mt = 1 - t
        x = mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0]
        y = mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]
        pts.append((p(x), p(y)))
    d = ImageDraw.Draw(layer)
    d.line(pts, fill=color + (255,), width=max(1, int(p(width_logical))), joint="curve")
    # pale upper highlight
    hi = [(x, y - p(1.2)) for x, y in pts]
    d.line(hi, fill=(186, 238, 172, 190), width=max(1, int(p(width_logical * 0.38))), joint="curve")


def draw_wave(layer, glow_layer):
    # Classic audio waveform: every bar is mirrored above/below the centre line (horizontal
    # symmetry), while the amplitude sequence across the first and second halves differs
    # (no left/right mirroring), like a real recorded signal.
    heights = [52, 96, 144, 84, 116, 152, 78, 122, 46]
    bar_w, gap = 32, 21
    center_y = 812
    total = len(heights) * bar_w + (len(heights) - 1) * gap
    x = (S - total) / 2
    for hgt in heights:
        x0 = int(round(p(x)))
        x1 = int(round(p(x + bar_w)))
        y0 = int(round(p(center_y - hgt / 2.0)))
        y1 = int(round(p(center_y + hgt / 2.0)))
        w, h = x1 - x0, y1 - y0
        radius = int(p(bar_w / 2))
        mask = Image.new("L", (w, h), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=255)
        # Vertical gradient mirrored around the middle of each bar (bright centre -> mint edges).
        arr = np.zeros((h, w, 4), dtype=np.uint8)
        ty = np.linspace(0.0, 1.0, h, dtype=np.float32)
        edge = np.array([166, 243, 206], dtype=np.float32)
        mid = np.array([255, 255, 252], dtype=np.float32)
        # 0 at edges, 1 at centre (compact glow)
        k = 1.0 - np.abs(ty - 0.5) * 2.0
        k = np.clip(k, 0.0, 1.0) ** 0.8
        for ch in range(3):
            col = edge[ch] + (mid[ch] - edge[ch]) * k
            arr[..., ch] = np.broadcast_to(col[:, None], (h, w)).astype(np.uint8)
        arr[..., 3] = np.asarray(mask)
        sprite = Image.fromarray(arr, "RGBA")

        blurred = sprite.filter(ImageFilter.GaussianBlur(p(9)))
        glow_layer.alpha_composite(blurred, dest=(x0, y0))
        layer.alpha_composite(sprite, dest=(x0, y0))
        x += bar_w + gap


def render_master():
    # --- Glassy emerald background ------------------------------------------------
    img_f = linear_gradient_rgb(
        N,
        [
            (0.0, (118, 238, 184)),
            (0.35, (46, 194, 154)),
            (0.70, (20, 154, 134)),
            (1.0, (11, 112, 108)),
        ],
        (0, 0),
        (N, N),
    )
    add_radial(img_f, p(240), p(150), p(620), (238, 255, 190), 0.52, 2.1)
    add_radial(img_f, p(850), p(330), p(540), (126, 244, 246), 0.38, 2.2)
    add_radial(img_f, p(720), p(910), p(520), (196, 248, 128), 0.26, 2.3)
    add_radial(img_f, p(512), p(540), p(440), (210, 255, 214), 0.22, 2.2)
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
    hd.rounded_rectangle([p(222), p(138), p(802), p(892)], radius=p(250), fill=(4, 62, 54, 62))
    halo = halo.filter(ImageFilter.GaussianBlur(p(22)))
    base = Image.alpha_composite(base, halo)

    # --- Emblem: bamboo stalks + leaves -------------------------------------------
    leaf_specs = [
        # base, angle, length, width, bend, base colour, tip colour
        ((326, 334), -163, 150, 16, 22, (72, 166, 108), (178, 236, 142)),
        ((338, 328), -110, 156, 16, 6, (82, 176, 114), (190, 242, 150)),
        ((348, 332), -34, 140, 15, -20, (74, 168, 110), (176, 235, 140)),
        ((678, 380), -150, 140, 15, 20, (70, 164, 106), (174, 234, 140)),
        ((686, 374), -92, 144, 15, 7, (80, 174, 112), (188, 240, 148)),
        ((696, 378), -30, 134, 14, -19, (74, 168, 110), (176, 235, 140)),
        ((496, 204), -152, 190, 17, 26, (86, 182, 118), (204, 248, 160)),
        ((528, 202), -28, 184, 16, -26, (86, 182, 118), (200, 246, 158)),
        ((512, 190), -88, 148, 16, 8, (112, 202, 128), (220, 252, 176)),
        ((520, 202), -60, 118, 14, -14, (100, 194, 124), (204, 248, 160)),
        # side branch leaves (right sprig)
        ((782, 490), -12, 130, 16, -16, (76, 170, 110), (184, 238, 148)),
        ((786, 486), -48, 126, 15, -12, (80, 174, 112), (190, 240, 150)),
        ((780, 494), 18, 100, 14, 12, (70, 162, 106), (172, 232, 138)),
        # side branch leaves (left sprig)
        ((254, 468), -168, 126, 16, 16, (76, 170, 110), (184, 238, 148)),
        ((250, 464), -124, 120, 15, 8, (80, 174, 112), (190, 240, 150)),
        ((256, 472), 160, 98, 14, 10, (70, 162, 106), (172, 232, 138)),
    ]
    stalk_specs = [
        # cx, width, top, bottom, nodes, colour stops, highlight
        (338, 78, 326, 694, [418, 510, 602],
         [(0.0, (218, 248, 204)), (0.30, (176, 234, 164)), (0.66, (132, 206, 146)), (1.0, (84, 166, 120))], 0.34),
        (686, 74, 372, 690, [454, 536, 618],
         [(0.0, (210, 244, 198)), (0.30, (166, 228, 160)), (0.66, (122, 196, 140)), (1.0, (78, 158, 116))], 0.32),
        (512, 90, 188, 704, [296, 404, 512, 620],
         [(0.0, (238, 255, 224)), (0.28, (204, 246, 184)), (0.64, (158, 226, 158)), (1.0, (104, 186, 134))], 0.42),
    ]
    # Draw back stalks first, then leaves on top so the bases blend into the caps.
    emblem_stalks = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    draw_culm(emblem_stalks, *stalk_specs[0])
    draw_culm(emblem_stalks, *stalk_specs[1])
    draw_culm(emblem_stalks, *stalk_specs[2])

    # Side branches growing from culm nodes (classic bamboo silhouette).
    draw_twig(emblem_stalks, (338 - 26, 510), (286, 476), (252, 464), 5.2)
    draw_twig(emblem_stalks, (686 + 24, 536), (750, 502), (784, 488), 5.2)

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
    glow_col.putalpha(glow.getchannel("A").point(lambda v: int(v * 0.68)))
    base = Image.alpha_composite(base, glow_col.filter(ImageFilter.GaussianBlur(p(14))))
    # Symmetric soft dark separation halo for the bars (no vertical offset).
    bar_shadow = Image.new("RGBA", (N, N), (1, 20, 18, 255))
    bar_shadow.putalpha(wave.getchannel("A").filter(ImageFilter.GaussianBlur(p(6))).point(lambda v: int(v * 0.50)))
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
