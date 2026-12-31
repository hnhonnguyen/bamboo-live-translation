#!/usr/bin/env python3
"""Generate the Bamboo Live Translation app icon + in-app logo.

Style: bold cartoon / vector illustration — curved lime-green bamboo culms with thick navy
outlines, pale cut-top openings, node joints, leafy sprigs, on a bright fresh mint squircle.
Writes app/Resources/AppIcon.icns, icon-1024/256/32.png and logo.png.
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

S = 1024
SS = 2
N = S * SS
U = float(SS)

# ---------------------------------------------------------------------------
# Palette
# ---------------------------------------------------------------------------
NAVY = (22, 54, 92, 255)
LIME = (142, 207, 64, 255)
LIME_LIGHT = (171, 224, 88, 255)
LIME_DARK = (103, 161, 51, 255)
LIME_DEEP = (80, 136, 43, 255)
YELLOW_GREEN = (224, 237, 116, 255)
CUT_TOP = (225, 238, 120, 255)
CUT_TOP_INNER = (205, 224, 92, 255)

STROKE_STALK = 30.0
STROKE_LEAF = 25.0
STROKE_NODE = 24.0
STROKE_TOP = 21.0


def p(v):
    return v * U


def cubic(p0, p1, p2, p3, t):
    mt = 1.0 - t
    x = mt ** 3 * p0[0] + 3 * mt * mt * t * p1[0] + 3 * mt * t * t * p2[0] + t ** 3 * p3[0]
    y = mt ** 3 * p0[1] + 3 * mt * mt * t * p1[1] + 3 * mt * t * t * p2[1] + t ** 3 * p3[1]
    return (x, y)


def cubic_tangent(p0, p1, p2, p3, t):
    mt = 1.0 - t
    dx = 3 * mt * mt * (p1[0] - p0[0]) + 6 * mt * t * (p2[0] - p1[0]) + 3 * t * t * (p3[0] - p2[0])
    dy = 3 * mt * mt * (p1[1] - p0[1]) + 6 * mt * t * (p2[1] - p1[1]) + 3 * t * t * (p3[1] - p2[1])
    L = math.hypot(dx, dy) or 1.0
    return (dx / L, dy / L)


# ---------------------------------------------------------------------------
# Background helpers
# ---------------------------------------------------------------------------

def linear_gradient_rgb(size, stops, start, end):
    y, x = np.mgrid[0:size, 0:size].astype(np.float32)
    dx, dy = end[0] - start[0], end[1] - start[1]
    denom = dx * dx + dy * dy
    t = np.clip(((x - start[0]) * dx + (y - start[1]) * dy) / denom, 0.0, 1.0)
    out = np.zeros((size, size, 3), dtype=np.float32)
    for i in range(len(stops) - 1):
        t0, c0 = stops[i]
        t1, c1 = stops[i + 1]
        seg = (t >= t0) & (t <= t1)
        local = np.clip((t - t0) / max(1e-6, t1 - t0), 0.0, 1.0)
        for k in range(3):
            out[..., k] = np.where(seg, c0[k] + (c1[k] - c0[k]) * local, out[..., k])
    return out


def add_radial(arr, cx, cy, radius, color, strength, power=2.0):
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    d = np.sqrt((x - cx) ** 2 + (y - cy) ** 2) / radius
    a = np.clip(1.0 - d, 0.0, 1.0) ** power * strength
    a = a[..., None]
    arr[:] = arr * (1.0 - a) + np.array(color, dtype=np.float32) * a


def superellipse_mask(size, exponent=4.6, inset=0.0):
    y, x = np.mgrid[0:size, 0:size].astype(np.float32)
    c = (size - 1) / 2.0
    half = size / 2.0 - inset
    nx = (x - c) / half
    ny = (y - c) / half
    d = (np.abs(nx) ** exponent + np.abs(ny) ** exponent) ** (1.0 / exponent)
    a = np.clip((1.0 - d) * (size * 0.75), 0.0, 1.0)
    return Image.fromarray((a * 255).astype(np.uint8), "L")


# ---------------------------------------------------------------------------
# Smooth sticker outlines (Gaussian dilation — avoids jagged thick-line joins)
# ---------------------------------------------------------------------------

def dilate_mask(mask, width_logical):
    sigma = p(width_logical) * 0.58
    blurred = mask.filter(ImageFilter.GaussianBlur(sigma))
    arr = np.asarray(blurred, dtype=np.float32)
    # Crisp vector-like edge: narrow AA ramp around the expanded boundary.
    a = np.clip((arr - 8.0) / 8.0, 0.0, 1.0)
    return Image.fromarray((a * 255).astype(np.uint8), "L")


def polygon_mask(poly):
    m = Image.new("L", (N, N), 0)
    ImageDraw.Draw(m).polygon(poly, fill=255)
    return m


def composite_sticker(img, mask, fill_layer, stroke_w=STROKE_STALK):
    outline_mask = dilate_mask(mask, stroke_w)
    outline = Image.new("RGBA", (N, N), NAVY)
    outline.putalpha(outline_mask)
    img.alpha_composite(outline)
    if fill_layer is not None:
        img.alpha_composite(fill_layer)


# ---------------------------------------------------------------------------
# Bamboo geometry
# ---------------------------------------------------------------------------

class Stalk:
    def __init__(self, p0, p1, p2, p3, w_bottom, w_top, node_ts, base_color, shade_color):
        self.p0, self.p1, self.p2, self.p3 = p0, p1, p2, p3
        self.w_bottom, self.w_top = w_bottom, w_top
        self.node_ts = node_ts
        self.base_color = base_color
        self.shade_color = shade_color

    def center(self, t):
        return cubic(self.p0, self.p1, self.p2, self.p3, t)

    def tangent(self, t):
        return cubic_tangent(self.p0, self.p1, self.p2, self.p3, t)

    def normal(self, t):
        tx, ty = self.tangent(t)
        return (-ty, tx)

    def half_width(self, t):
        base = self.w_bottom + (self.w_top - self.w_bottom) * t
        pinch = 1.0
        for nt in self.node_ts:
            d = t - nt
            pinch -= 0.075 * math.exp(-(d / 0.030) ** 2)
        return 0.5 * base * pinch


LEFT_STALK = Stalk(
    p0=(398, 845), p1=(382, 630), p2=(392, 405), p3=(424, 165),
    w_bottom=154, w_top=140, node_ts=[0.25, 0.50, 0.75],
    base_color=LIME, shade_color=LIME_DARK,
)

RIGHT_STALK = Stalk(
    p0=(610, 850), p1=(634, 660), p2=(640, 475), p3=(654, 274),
    w_bottom=142, w_top=130, node_ts=[0.25, 0.50, 0.75],
    base_color=(137, 202, 61, 255), shade_color=(99, 158, 49, 255),
)


def scaled_pt(pt):
    return (p(pt[0]), p(pt[1]))


def stalk_polygon(st: Stalk, samples=140):
    left_pts, right_pts = [], []
    for i in range(samples + 1):
        t = i / samples
        c = st.center(t)
        n = st.normal(t)
        hw = st.half_width(t)
        left_pts.append(scaled_pt((c[0] - n[0] * hw, c[1] - n[1] * hw)))
        right_pts.append(scaled_pt((c[0] + n[0] * hw, c[1] + n[1] * hw)))

    # Shallow curved bottom edge (organic cut base, not a semicircle/pill).
    c0 = st.center(0.0)
    n0 = st.normal(0.0)
    t0 = st.tangent(0.0)
    hw0 = st.half_width(0.0)
    depth = 15.0
    bottom_arc = []
    for i in range(1, 24):
        ang = math.pi * (1.0 - i / 24.0)
        nx = n0[0] * hw0 * math.cos(ang) + (-t0[0]) * depth * math.sin(ang)
        ny = n0[1] * hw0 * math.cos(ang) + (-t0[1]) * depth * math.sin(ang)
        bottom_arc.append(scaled_pt((c0[0] + nx, c0[1] + ny)))

    return left_pts + right_pts[::-1] + bottom_arc


def point_scaled_on_stalk(st: Stalk, t, offset_norm):
    c = st.center(t)
    n = st.normal(t)
    hw = st.half_width(t)
    return scaled_pt((c[0] + n[0] * hw * offset_norm, c[1] + n[1] * hw * offset_norm))


def thick_curve_polygon(points_logical, thickness_logical, samples_per_curve=None):
    """Polygon for a thick smooth curve (round-ish ends handled by caller/overlap)."""
    pts = [scaled_pt(q) for q in points_logical]
    half = p(thickness_logical) / 2.0
    upper, lower = [], []
    for i, (x, y) in enumerate(pts):
        if i == 0:
            dx, dy = pts[1][0] - x, pts[1][1] - y
        elif i == len(pts) - 1:
            dx, dy = x - pts[i - 1][0], y - pts[i - 1][1]
        else:
            dx, dy = pts[i + 1][0] - pts[i - 1][0], pts[i + 1][1] - pts[i - 1][1]
        L = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / L, dx / L
        upper.append((x + nx * half, y + ny * half))
        lower.append((x - nx * half, y - ny * half))
    return upper + lower[::-1]


def capsule_polygon(a_logical, b_logical, radius_logical, steps=10):
    ax, ay = scaled_pt(a_logical)
    bx, by = scaled_pt(b_logical)
    r = p(radius_logical)
    dx, dy = bx - ax, by - ay
    L = math.hypot(dx, dy) or 1.0
    ux, uy = dx / L, dy / L
    nx, ny = -uy, ux
    pts = []
    # cap around b
    ang0 = math.atan2(uy, ux)
    for i in range(steps + 1):
        a = ang0 - math.pi / 2 + math.pi * i / steps
        pts.append((bx + math.cos(a) * r, by + math.sin(a) * r))
    # cap around a
    ang1 = math.atan2(-uy, -ux)
    for i in range(steps + 1):
        a = ang1 - math.pi / 2 + math.pi * i / steps
        pts.append((ax + math.cos(a) * r, ay + math.sin(a) * r))
    return pts


def ellipse_polygon(center_logical, axis_u, axis_v, ru, rv, samples=64, offset_v=0.0):
    """Rotated ellipse; axis_u/axis_v are unit logical vectors, radii logical."""
    cu, cv = center_logical
    pts = []
    for i in range(samples):
        a = 2.0 * math.pi * i / samples
        x = cu + axis_u[0] * ru * math.cos(a) + axis_v[0] * (rv * math.sin(a) + offset_v)
        y = cv + axis_u[1] * ru * math.cos(a) + axis_v[1] * (rv * math.sin(a) + offset_v)
        pts.append(scaled_pt((x, y)))
    return pts


def draw_stalk_layer(img, st: Stalk, dashes):
    poly = stalk_polygon(st)
    culm_mask = polygon_mask(poly)

    # Fill layer: base colour + clipped darker/lighter bands.
    fill = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(fill).polygon(poly, fill=st.base_color)

    shade_pts = [point_scaled_on_stalk(st, i / 80.0, 0.18) for i in range(81)]
    shade_pts += [point_scaled_on_stalk(st, i / 80.0, 1.18) for i in range(80, -1, -1)]
    shade_mask = ImageChops.multiply(polygon_mask(shade_pts), culm_mask)
    shade = Image.new("RGBA", (N, N), st.shade_color)
    shade.putalpha(shade_mask)
    fill.alpha_composite(shade)

    hi_pts = [point_scaled_on_stalk(st, i / 80.0, -0.64) for i in range(81)]
    hi_pts += [point_scaled_on_stalk(st, i / 80.0, -0.30) for i in range(80, -1, -1)]
    hi_mask = ImageChops.multiply(polygon_mask(hi_pts), culm_mask)
    hi = Image.new("RGBA", (N, N), (188, 233, 102, 255))
    hi.putalpha(hi_mask.point(lambda v: int(v * 0.78)))
    fill.alpha_composite(hi)

    composite_sticker(img, culm_mask, fill, STROKE_STALK)
    draw = ImageDraw.Draw(img)

    # Node joints: bold navy curved bands.
    half_hw = st.half_width(0.5)
    for nt in st.node_ts:
        c = st.center(nt)
        n = st.normal(nt)
        tg = st.tangent(nt)
        hw = st.half_width(nt)
        band_pts = []
        for i in range(31):
            f = -1.06 + 2.12 * (i / 30.0)
            bow = 7.0 * (1.0 - min(1.0, abs(f / 1.06)) ** 2)
            x = c[0] + n[0] * hw * f + (-tg[0]) * bow
            y = c[1] + n[1] * hw * f + (-tg[1]) * bow
            band_pts.append((x, y))
        band_poly = thick_curve_polygon(band_pts, STROKE_NODE)
        draw.polygon(band_poly, fill=NAVY)
        # round caps at band ends
        for end in (band_pts[0], band_pts[-1]):
            ex, ey = scaled_pt(end)
            r = p(STROKE_NODE) / 2.0
            draw.ellipse([ex - r, ey - r, ex + r, ey + r], fill=NAVY)

    # Accent dashes inside selected internodes.
    for seg_idx in dashes:
        t0 = 0.0 if seg_idx == 0 else st.node_ts[seg_idx - 1]
        t1 = st.node_ts[seg_idx] if seg_idx < len(st.node_ts) else 1.0
        tm = (t0 + t1) / 2.0
        c = st.center(tm)
        tg = st.tangent(tm)
        n = st.normal(tm)
        hw = st.half_width(tm)
        center = (c[0] + n[0] * hw * 0.20, c[1] + n[1] * hw * 0.20)
        half_len = 17.0
        a = (center[0] - tg[0] * half_len, center[1] - tg[1] * half_len)
        b = (center[0] + tg[0] * half_len, center[1] + tg[1] * half_len)
        draw.polygon(capsule_polygon(a, b, 6.5), fill=NAVY)

    # Top cut opening: navy ellipse with pale yellow-green interior.
    top = st.center(1.0)
    n_top = st.normal(1.0)
    tg_top = st.tangent(1.0)
    hw_top = st.half_width(1.0) * 1.00
    outer = ellipse_polygon(top, n_top, tg_top, hw_top, 29.0)
    draw.polygon(outer, fill=NAVY)
    inner = ellipse_polygon(top, n_top, tg_top, hw_top - 14.0, 15.5, offset_v=1.0)
    draw.polygon(inner, fill=CUT_TOP)
    inner2 = ellipse_polygon(top, n_top, tg_top, (hw_top - 14.0) * 0.70, 8.5, offset_v=3.6)
    draw.polygon(inner2, fill=CUT_TOP_INNER)


# ---------------------------------------------------------------------------
# Leaves
# ---------------------------------------------------------------------------

def leaf_polygon_scaled(base_logical, angle_deg, length_logical, half_width_logical, bend_deg, samples=44):
    bx, by = p(base_logical[0]), p(base_logical[1])
    angle = math.radians(angle_deg)
    length = p(length_logical)
    width = p(half_width_logical)
    bend = math.radians(bend_deg)
    tip_angle = angle + bend
    p0 = (bx, by)
    p1 = (bx + math.cos(angle) * length * 0.50, by + math.sin(angle) * length * 0.50)
    p2 = (bx + math.cos(tip_angle) * length, by + math.sin(tip_angle) * length)

    centers, tangents = [], []
    for i in range(samples + 1):
        t = i / samples
        mt = 1.0 - t
        x = mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0]
        y = mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]
        tx = 2 * mt * (p1[0] - p0[0]) + 2 * t * (p2[0] - p1[0])
        ty = 2 * mt * (p1[1] - p0[1]) + 2 * t * (p2[1] - p1[1])
        L = math.hypot(tx, ty) or 1.0
        centers.append((x, y))
        tangents.append((tx / L, ty / L))

    left_pts, right_pts = [], []
    for i, ((x, y), (tx, ty)) in enumerate(zip(centers, tangents)):
        t = i / samples
        w = width * (math.sin(math.pi * (t ** 0.86)) ** 0.85)
        nx, ny = -ty, tx
        left_pts.append((x + nx * w, y + ny * w))
        right_pts.append((x - nx * w, y - ny * w))
    return left_pts + right_pts[::-1]


def draw_leaf(img, base_logical, angle_deg, length, half_width, bend_deg, fill):
    poly = leaf_polygon_scaled(base_logical, angle_deg, length, half_width, bend_deg)
    mask = polygon_mask(poly)
    layer = Image.new("RGBA", (N, N), fill)
    layer.putalpha(mask)
    composite_sticker(img, mask, layer, STROKE_LEAF)


def edge_point(st: Stalk, t, side):
    c = st.center(t)
    n = st.normal(t)
    hw = st.half_width(t)
    # Sit inside the thick navy outer outline band so leaf bases merge into it.
    d = hw + 22.0
    return (c[0] + n[0] * d * side, c[1] + n[1] * d * side)


# ---------------------------------------------------------------------------
# Render
# ---------------------------------------------------------------------------

def render_master():
    # Bright, fresh mint background with soft sunny glows.
    bg = linear_gradient_rgb(
        N,
        [
            (0.0, (248, 255, 250)),
            (0.45, (218, 251, 236)),
            (1.0, (164, 240, 212)),
        ],
        (0, 0),
        (N, N),
    )
    add_radial(bg, p(250), p(160), p(620), (232, 255, 238), 0.45, 2.1)
    add_radial(bg, p(840), p(360), p(540), (154, 246, 240), 0.40, 2.2)
    add_radial(bg, p(780), p(900), p(520), (192, 250, 178), 0.22, 2.3)
    add_radial(bg, p(512), p(520), p(460), (255, 255, 252), 0.30, 2.1)
    for k in range(3):
        bg[..., k] = np.clip(bg[..., k], 0, 255)
    img = Image.fromarray(np.dstack([bg.astype(np.uint8), np.full((N, N), 255, dtype=np.uint8)]), "RGBA")

    # Culms first; leaves grow from the outer outline band so the full blade stays visible.
    draw_stalk_layer(img, RIGHT_STALK, dashes=[1, 3])
    draw_stalk_layer(img, LEFT_STALK, dashes=[0, 2])

    left_anchor = edge_point(LEFT_STALK, LEFT_STALK.node_ts[2], side=-1)
    right_anchor = edge_point(RIGHT_STALK, RIGHT_STALK.node_ts[1], side=+1)

    # Left crown cluster.
    draw_leaf(img, (left_anchor[0], left_anchor[1] - 20), -112, 150, 31, -18, YELLOW_GREEN)
    draw_leaf(img, (left_anchor[0], left_anchor[1] + 2), -172, 160, 33, 8, LIME)
    draw_leaf(img, (left_anchor[0], left_anchor[1] + 24), 138, 130, 30, -12, LIME_LIGHT)

    # Right sprig cluster.
    draw_leaf(img, (right_anchor[0], right_anchor[1] - 20), -68, 140, 30, 16, LIME)
    draw_leaf(img, (right_anchor[0], right_anchor[1] + 2), -8, 155, 32, 10, LIME_LIGHT)
    draw_leaf(img, (right_anchor[0], right_anchor[1] + 24), 52, 128, 29, -12, YELLOW_GREEN)

    # Squircle mask + bright rim.
    outer_mask = superellipse_mask(N, exponent=4.6)
    inner_mask = superellipse_mask(N, exponent=4.6, inset=p(8))
    rim_mask = ImageChops.subtract(outer_mask, inner_mask)
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    t = np.clip((x + y) / (2.0 * N), 0.0, 1.0)
    rim_alpha = (0.9 * (1 - t) + 0.35) * np.asarray(rim_mask, dtype=np.float32) / 255.0
    rim = np.zeros((N, N, 4), dtype=np.uint8)
    rim[..., 0] = 255
    rim[..., 1] = 255
    rim[..., 2] = 255
    rim[..., 3] = np.clip(rim_alpha * 255, 0, 255).astype(np.uint8)
    img.alpha_composite(Image.fromarray(rim, "RGBA"))

    # Thin soft green edge so the icon reads on white backgrounds.
    edge_mask = ImageChops.subtract(outer_mask, superellipse_mask(N, exponent=4.6, inset=p(2.6)))
    edge = Image.new("RGBA", (N, N), (86, 174, 126, 255))
    edge.putalpha(edge_mask.point(lambda v: int(v * 0.55)))
    img.alpha_composite(edge)

    out = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    out.paste(img, (0, 0), outer_mask)
    return out.resize((S, S), Image.Resampling.LANCZOS)


def resized_square(master, size):
    return master.resize((size, size), Image.Resampling.LANCZOS)


def main():
    master = render_master()
    resources = RES if len(sys.argv) < 2 else sys.argv[1]
    os.makedirs(resources, exist_ok=True)

    master.save(os.path.join(resources, "icon-1024.png"))
    resized_square(master, 256).save(os.path.join(resources, "icon-256.png"))
    resized_square(master, 128).save(os.path.join(resources, "logo.png"))
    resized_square(master, 32).save(os.path.join(resources, "icon-32.png"))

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
