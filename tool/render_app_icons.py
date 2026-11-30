#!/usr/bin/env python3
"""Render the workspace mark for the installed app and browser with Pillow."""

from pathlib import Path
import json

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
CANVAS = 2048
SHELL = '#101210'
TILE = '#222923'
EDGE = '#39463c'
MARK = '#dcead9'


def render(opaque):
    mode = 'RGB' if opaque else 'RGBA'
    image = Image.new(mode, (CANVAS, CANVAS), SHELL if opaque else (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)

    def px(fraction):
        return round(fraction * CANVAS)

    inset = .13 if opaque else .055
    draw.rounded_rectangle(
        (px(inset), px(inset), px(1 - inset) - 1, px(1 - inset) - 1),
        radius=px(.195), fill=TILE, outline=EDGE, width=px(.012),
    )

    # Sidebar mark in lib/workspace_chrome.dart, centered in the tile.
    def point(x, y):
        return px(.5 + (x - 10.5) * .035), px(.5 + (y - 10) * .035)

    width = px(.077)
    radius = width // 2

    def stroke(points):
        draw.line(points, fill=MARK, width=width, joint='curve')
        for x, y in points:
            draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=MARK)

    stroke([point(15.5, 4), point(5.5, 4), point(5.5, 16), point(15.5, 16)])
    stroke([point(5.5, 10), point(12.8, 10)])
    return image


def write(image, path, size):
    image.resize((size, size), Image.Resampling.LANCZOS).save(path, optimize=True)


def write_apple_icons(platform, image):
    directory = ROOT / platform / 'Runner/Assets.xcassets/AppIcon.appiconset'
    catalog = json.loads((directory / 'Contents.json').read_text())
    for icon in catalog['images']:
        size = float(icon['size'].split('x')[0])
        scale = int(icon['scale'].removesuffix('x'))
        filename = icon.get('filename')
        if filename:
            write(image, directory / filename, round(size * scale))


def main():
    rounded = render(opaque=False)
    opaque = render(opaque=True)
    web = ROOT / 'web'
    write(rounded, web / 'favicon.png', 32)
    for size in (192, 512):
        write(rounded, web / f'icons/Icon-{size}.png', size)
        write(opaque, web / f'icons/Icon-maskable-{size}.png', size)

    write_apple_icons('ios', opaque)
    write_apple_icons('macos', rounded)
    android = ROOT / 'android/app/src/main/res'
    sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
    for density, size in sizes.items():
        write(rounded, android / f'mipmap-{density}/ic_launcher.png', size)


if __name__ == '__main__':
    main()
