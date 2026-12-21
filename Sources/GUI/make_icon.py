#!/usr/bin/env python3
"""Generate GeminiAutoContinue.app icon (macOS squircle, Gemini-like 4-point sparkle
with green check badge, dark warm background)."""
import math, os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1] if len(sys.argv) > 1 else "icon_1024.png"
SIZE = 1024
SS = 4  # supersample

def squircle_path(n=400, power=5.0, margin=0.10):
    """Superellipse (squircle) points in 0..1 normalized box."""
    pts = []
    half = 0.5 - margin
    c = 0.5
    for i in range(n):
        t = 2 * math.pi * i / n
        ct, st = math.cos(t), math.sin(t)
        x = c + half * (abs(ct) ** (2.0 / power)) * (1 if ct >= 0 else -1)
        y = c + half * (abs(st) ** (2.0 / power)) * (1 if st >= 0 else -1)
        pts.append((x, y))
    return pts

def lerp(c1, c2, t):
    return tuple(int(round(a + (b - a) * t)) for a, b in zip(c1, c2))

def gradient_layer(size, top, bottom):
    arr = np.zeros((size, size, 3), dtype=np.float32)
    for y in range(size):
        t = y / (size - 1)
        arr[y, :, :] = [top[i] + (bottom[i] - top[i]) * t for i in range(3)]
    return arr

def sparkle_points(cx, cy, r, waist=0.22, n=240):
    """4-point sparkle (astroid-like): x = r*cos^3(t), y = r*sin^3(t) blended."""
    pts = []
    for i in range(n):
        t = 2 * math.pi * i / n
        ct, st = math.cos(t), math.sin(t)
        # astroid shape: |x|^(2/3)+|y|^(2/3)=r^(2/3)
        x = r * (abs(ct) ** 3) * (1 if ct >= 0 else -1)
        y = r * (abs(st) ** 3) * (1 if st >= 0 else -1)
        # pull inward a bit to get rounded, less spiky star
        pts.append((cx + x * (1 - waist * 0.0), cy + y))
    return pts

def make_icon():
    S = SIZE * SS
    # --- background: rounded squircle, warm plum/charcoal gradient ---
    bg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    pts = [(x * S, y * S) for x, y in squircle_path()]
    md.polygon(pts, fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(SS * 0.6))

    grad = gradient_layer(S, (92, 70, 84), (40, 32, 44))  # plum top -> deep charcoal
    bg_arr = np.zeros((S, S, 4), dtype=np.uint8)
    bg_arr[:, :, :3] = grad.astype(np.uint8)
    bg_arr[:, :, 3] = 255
    bg = Image.fromarray(bg_arr, "RGBA")
    bg.putalpha(mask)

    # subtle radial highlight top-left
    hl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hl)
    hd.ellipse([-S * 0.35, -S * 0.55, S * 0.85, S * 0.45], fill=(255, 255, 255, 26))
    hl = hl.filter(ImageFilter.GaussianBlur(S * 0.06))
    bg = Image.alpha_composite(bg, Image.composite(hl, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))

    # --- inner card (white rounded square) to echo Gemini's white tile ---
    card = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    cd = ImageDraw.Draw(card)
    pad = int(S * 0.20)
    cd.rounded_rectangle([pad, pad, S - pad, S - pad], radius=int(S * 0.13), fill=(252, 251, 253, 255))
    # card shadow
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle([pad, pad + int(S * 0.012), S - pad, S - pad + int(S * 0.012)],
                         radius=int(S * 0.13), fill=(0, 0, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.022))
    bg = Image.alpha_composite(bg, Image.composite(shadow, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))
    bg = Image.alpha_composite(bg, card)

    # --- Gemini-style gradient sparkle ---
    cx, cy = S * 0.475, S * 0.475
    r = S * 0.215
    sp_mask = Image.new("L", (S, S), 0)
    spd = ImageDraw.Draw(sp_mask)
    spd.polygon(sparkle_points(cx, cy, r), fill=255)
    # soften corners a touch
    sp_mask = sp_mask.filter(ImageFilter.GaussianBlur(SS * 0.8))

    # gradient colors across sparkle: blue -> purple -> red/orange -> yellow -> green
    ys, xs = np.mgrid[0:S, 0:S].astype(np.float32)
    nx = (xs - (cx - r)) / (2 * r)
    ny = (ys - (cy - r)) / (2 * r)
    # Gemini-style gradient: 4 quadrants meeting at center.
    # top -> red/orange, right -> blue, bottom -> green, left -> yellow/pink
    dx = (xs - cx) / r
    dy = (ys - cy) / r
    ang = np.arctan2(dy, dx)  # -pi..pi, 0 = right
    # color stops by angle (clockwise from right)
    # right(0)=blue, bottom-right=cyan/blue, bottom(-pi/2)=green, left(pi)=yellow,
    # top(pi/2)=red, top-right=purple
    def stop_color(deg):
        # deg 0=right, 90=bottom, 180=left, 270=top (clockwise screen coords)
        table = [
            (0,   (66, 133, 244)),
            (45,  (52, 168, 255)),
            (90,  (52, 168, 83)),
            (135, (155, 200, 60)),
            (180, (251, 188, 5)),
            (225, (244, 120, 80)),
            (270, (234, 67, 53)),
            (315, (168, 85, 247)),
            (360, (66, 133, 244)),
        ]
        d = deg % 360
        for i in range(len(table) - 1):
            a0, c0 = table[i]; a1, c1 = table[i + 1]
            if a0 <= d <= a1:
                t = (d - a0) / (a1 - a0)
                return [c0[k] + (c1[k] - c0[k]) * t for k in range(3)]
        return list(table[0][1])
    # screen coords: y down. angle in screen: atan2(dy, dx); 0=right, +90=down
    deg = (np.degrees(ang)) % 360
    # quantize to build LUT
    lut = np.array([stop_color(d) for d in range(361)], dtype=np.float32)
    idx = np.clip(np.round(deg).astype(np.int32), 0, 360)
    col = lut[idx]
    # blend toward white near center for a soft glow
    rad = np.sqrt(dx * dx + dy * dy)
    glow = np.clip(1 - rad / 0.42, 0, 1)[..., None] * 0.28
    col = col * (1 - glow) + np.array([255, 255, 255], dtype=np.float32)[None, None, :] * glow
    sp_rgba = np.zeros((S, S, 4), dtype=np.uint8)
    sp_rgba[:, :, :3] = np.clip(col, 0, 255).astype(np.uint8)
    sp_rgba[:, :, 3] = np.array(sp_mask, dtype=np.uint8)
    sparkle = Image.fromarray(sp_rgba, "RGBA")
    bg = Image.alpha_composite(bg, sparkle)

    # --- green check badge (bottom-right, on the card edge) ---
    bx, by = S * 0.705, S * 0.705
    br = S * 0.135
    badge = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(badge)
    # white ring
    bd.ellipse([bx - br - S * 0.028, by - br - S * 0.028, bx + br + S * 0.028, by + br + S * 0.028],
               fill=(255, 255, 255, 255))
    # green disc
    bd.ellipse([bx - br, by - br, bx + br, by + br], fill=(34, 197, 94, 255))
    # check mark
    w = int(S * 0.030)
    p1 = (bx - br * 0.42, by + br * 0.02)
    p2 = (bx - br * 0.10, by + br * 0.34)
    p3 = (bx + br * 0.48, by - br * 0.32)
    bd.line([p1, p2, p3], fill=(255, 255, 255, 255), width=w, joint="curve")
    for p in (p1, p2, p3):
        bd.ellipse([p[0] - w / 2, p[1] - w / 2, p[0] + w / 2, p[1] + w / 2], fill=(255, 255, 255, 255))
    # badge shadow
    bsh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bsd = ImageDraw.Draw(bsh)
    bsd.ellipse([bx - br - S * 0.01, by - br + S * 0.01, bx + br + S * 0.01, by + br + S * 0.03], fill=(0, 0, 0, 90))
    bsh = bsh.filter(ImageFilter.GaussianBlur(S * 0.014))
    bg = Image.alpha_composite(bg, bsh)
    bg = Image.alpha_composite(bg, badge)

    out = bg.resize((SIZE, SIZE), Image.LANCZOS)
    out.save(OUT)
    print("wrote", OUT)

if __name__ == "__main__":
    make_icon()
