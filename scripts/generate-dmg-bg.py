#!/usr/bin/env python3
"""
Generates a high-resolution (Retina 2x, 1280x800 px -> 640x400 pt) macOS DMG installer
background matching a clean minimal studio aesthetic:
- Pure white canvas with subtle curved perspective grid lines sweeping inward toward the bottom
- Crisp centered thin right-pointing arrow guiding NotchFlow.app -> Applications
"""

import math
import os
import struct
import sys
import zlib


def generate_dmg_background(output_path: str, width: int = 1280, height: int = 800) -> None:
    # White RGB canvas (flat bytearray for fast Python rendering)
    buf = bytearray([255] * (width * height * 3))

    def blend_pixel(x: int, y: int, r: int, g: int, b: int, alpha: float) -> None:
        if x < 0 or x >= width or y < 0 or y >= height or alpha <= 0.0:
            return
        if alpha > 1.0:
            alpha = 1.0
        idx = (y * width + x) * 3
        inv = 1.0 - alpha
        buf[idx] = int(buf[idx] * inv + r * alpha + 0.5)
        buf[idx + 1] = int(buf[idx + 1] * inv + g * alpha + 0.5)
        buf[idx + 2] = int(buf[idx + 2] * inv + b * alpha + 0.5)

    def draw_aa_segment(
        x0: float,
        y0: float,
        x1: float,
        y1: float,
        r: int,
        g: int,
        b: int,
        thickness: float,
        alpha: float,
    ) -> None:
        dx = x1 - x0
        dy = y1 - y0
        length_sq = dx * dx + dy * dy
        if length_sq == 0.0:
            return
        half_w = thickness * 0.5
        pad = half_w + 1.5
        min_x = max(0, int(math.floor(min(x0, x1) - pad)))
        max_x = min(width - 1, int(math.ceil(max(x0, x1) + pad)))
        min_y = max(0, int(math.floor(min(y0, y1) - pad)))
        max_y = min(height - 1, int(math.ceil(max(y0, y1) + pad)))

        for py in range(min_y, max_y + 1):
            for px in range(min_x, max_x + 1):
                t = ((px - x0) * dx + (py - y0) * dy) / length_sq
                if t < 0.0:
                    t = 0.0
                elif t > 1.0:
                    t = 1.0
                cx = x0 + t * dx
                cy = y0 + t * dy
                dist = math.hypot(px - cx, py - cy)
                if dist <= half_w + 1.0:
                    cov = max(0.0, min(1.0, half_w + 0.5 - dist))
                    if cov > 0.0:
                        blend_pixel(px, py, r, g, b, alpha * cov)

    # 1. Subtle curved architectural perspective grid (similar to Grok Build Installer)
    # Soft cool gray lines, slightly stronger near bottom curve and ultra-light in center
    grid_color = (224, 227, 232)
    cx = width * 0.5

    # Vertical lines: straight near top, smoothly bowing outward toward the bottom corners
    num_v_cols = 14
    col_spacing = width / num_v_cols
    steps = 48
    for i in range(-1, num_v_cols + 2):
        base_x = i * col_spacing
        norm_dx = (base_x - cx) / cx  # -1..+1
        prev = None
        for s in range(steps + 1):
            v = s / steps  # 0 at top, 1 at bottom
            # Smooth perspective curve bowing outward in lower 40%
            bend = max(0.0, (v - 0.52) / 0.48)
            curve_x = base_x + norm_dx * (bend ** 2.35) * (width * 0.145)
            curve_y = v * height
            if prev is not None:
                # Gently fade near center behind icons/arrow, crisp along edges & bottom
                edge_boost = 0.55 + 0.45 * min(1.0, abs(norm_dx) * 0.9 + bend * 0.7)
                draw_aa_segment(
                    prev[0], prev[1], curve_x, curve_y,
                    grid_color[0], grid_color[1], grid_color[2],
                    thickness=1.6,
                    alpha=0.68 * edge_boost,
                )
            prev = (curve_x, curve_y)

    # Horizontal lines: even spacing near top, softly compressing with slight upward arch near bottom
    row_positions = []
    y_acc = 0.0
    base_row = height / 9.2
    for r_idx in range(12):
        row_positions.append(y_acc)
        # Compress spacing progressively toward the bottom horizon
        factor = 1.0 if r_idx < 5 else max(0.42, 1.0 - (r_idx - 4) * 0.11)
        y_acc += base_row * factor
        if y_acc > height + 20:
            break

    h_steps = 48
    for base_y in row_positions:
        v = base_y / height
        bend = max(0.0, (v - 0.55) / 0.45)
        prev = None
        for s in range(h_steps + 1):
            u = s / h_steps
            px = u * width
            norm_dx = (px - cx) / cx
            # Subtle bowl curvature near bottom edges
            py = base_y - (1.0 - norm_dx * norm_dx) * (bend ** 2.0) * 14.0
            if prev is not None:
                alpha = 0.60 + 0.28 * bend
                draw_aa_segment(
                    prev[0], prev[1], px, py,
                    grid_color[0], grid_color[1], grid_color[2],
                    thickness=1.6,
                    alpha=alpha,
                )
            prev = (px, py)

    # 2. Very subtle soft white radial vignette in the center so app icon, arrow & Applications pop cleanly
    vignette_cy = height * 0.47
    rx = width * 0.36
    ry = height * 0.30
    for py in range(int(vignette_cy - ry), int(vignette_cy + ry)):
        if py < 0 or py >= height:
            continue
        dy_n = (py - vignette_cy) / ry
        dy2 = dy_n * dy_n
        if dy2 >= 1.0:
            continue
        max_dx = int(rx * math.sqrt(1.0 - dy2))
        x_start = max(0, int(cx) - max_dx)
        x_end = min(width - 1, int(cx) + max_dx)
        for px in range(x_start, x_end + 1):
            dx_n = (px - cx) / rx
            d2 = dx_n * dx_n + dy2
            if d2 < 1.0:
                fade = (1.0 - d2) ** 1.8 * 0.48
                blend_pixel(px, py, 255, 255, 255, fade)

    # 3. Crisp minimal centered black arrow (matching Grok Build Installer)
    # Icon centers in Finder are at (185, 195) pt and (455, 195) pt -> (370, 390) px and (910, 390) px
    arrow_y = 390.0
    shaft_x0 = 556.0
    shaft_x1 = 720.0
    head_len = 22.0
    head_half_h = 19.0
    arrow_color = (26, 26, 28)

    draw_aa_segment(shaft_x0, arrow_y, shaft_x1 - 2.0, arrow_y, *arrow_color, thickness=4.8, alpha=0.96)
    draw_aa_segment(shaft_x1 - head_len, arrow_y - head_half_h, shaft_x1, arrow_y, *arrow_color, thickness=4.8, alpha=0.96)
    draw_aa_segment(shaft_x1 - head_len, arrow_y + head_half_h, shaft_x1, arrow_y, *arrow_color, thickness=4.8, alpha=0.96)

    # Encode RGB buffer to standard PNG (with Retina 144 DPI pHYs chunk so Finder maps 1280x800 -> 640x400 pt)
    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    write_png(output_path, width, height, buf, dpi=144)


def write_png(path: str, width: int, height: int, rgb_bytes: bytearray, dpi: int = 144) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw_rows = bytearray()
    stride = width * 3
    for y in range(height):
        raw_rows.append(0)  # Filter type 0 (None)
        start = y * stride
        raw_rows.extend(rgb_bytes[start : start + stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    ppm = int(round(dpi / 0.0254))
    phys = struct.pack(">IIB", ppm, ppm, 1)
    idat = zlib.compress(bytes(raw_rows), level=6)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"pHYs", phys))
        f.write(chunk(b"IDAT", idat))
        f.write(chunk(b"IEND", b""))


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "assets/dmg-background.png"
    generate_dmg_background(out)
    print(f"Generated DMG background: {out}")
