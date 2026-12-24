"""Render BiLiMusic's original vinyl texture and welcome illustration."""

import argparse
import math
from pathlib import Path
import random

from PIL import Image, ImageDraw, ImageFilter, PngImagePlugin


def byte(value):
    return max(0, min(255, round(value)))


def vinyl_texture():
    size = 960
    center = (size - 1) / 2
    noise = random.Random(20261223)
    points = []
    for row in range(size):
        y = (row - center) / center
        for column in range(size):
            x = (column - center) / center
            radius = math.hypot(x, y)
            alpha = byte((1 - radius) * center * 255)
            if not alpha:
                points.append((0, 0, 0, 0))
                continue
            grain = noise.uniform(-1.2, 1.2)
            if radius < .34:
                rings = 3 * math.cos(108 * radius) + 2 * math.cos(370 * radius)
                label_light = max(0, 1 - radius / .34) * 11 - x * 14
                color = (111 + label_light + rings, 48 + label_light + rings, 40 + label_light + rings)
            else:
                spokes = x * .70 + y * .71
                reflection = 30 * math.exp(-((spokes - .20) / .15) ** 2)
                reflection += 14 * math.exp(-((spokes + .52) / .09) ** 2)
                grooves = 4 * math.cos(510 * radius) + 2 * math.cos(970 * radius)
                stylus_edge = 12 * math.exp(-((radius - .97) / .012) ** 2)
                value = 19 + grooves + reflection + stylus_edge
                color = (value + 5, value + 1, value)
            points.append(tuple(byte(value + grain) for value in color) + (alpha,))
    texture = Image.new('RGBA', (size, size))
    texture.putdata(points)
    return texture


def welcome_artwork(texture):
    width, height = 1600, 900
    noise = random.Random(1271)
    pixels = []
    for row in range(height):
        y = row / height
        for column in range(width):
            x = column / width
            amber = math.exp(-(((x - .91) / .47) ** 2 + ((y - .08) / .65) ** 2))
            blue = math.exp(-(((x - .04) / .48) ** 2 + ((y - .86) / .50) ** 2))
            grain = noise.uniform(-1.4, 1.4)
            pixels.append(tuple(byte(channel + grain) for channel in (
                21 + 27 * amber + 3 * blue,
                20 + 11 * amber + 11 * blue,
                25 + 4 * amber + 16 * blue,
            )) + (255,))
    canvas = Image.new('RGBA', (width, height))
    canvas.putdata(pixels)

    deck = Image.new('RGBA', canvas.size)
    draw = ImageDraw.Draw(deck)
    draw.rounded_rectangle((852, 86, 1688, 871), 65, fill=(5, 5, 8, 142))
    canvas.alpha_composite(deck.filter(ImageFilter.GaussianBlur(26)))
    deck = Image.new('RGBA', canvas.size)
    draw = ImageDraw.Draw(deck)
    draw.rounded_rectangle((857, 62, 1690, 865), 66, fill=(41, 31, 32, 255), outline=(101, 72, 62, 220), width=2)
    draw.rounded_rectangle((875, 80, 1671, 846), 55, outline=(92, 66, 59, 105), width=2)
    canvas.alpha_composite(deck)
    canvas.alpha_composite(texture.resize((728, 728), Image.Resampling.LANCZOS), (887, 118))

    details = Image.new('RGBA', canvas.size)
    draw = ImageDraw.Draw(details)
    draw.ellipse((1451, 121, 1545, 215), fill=(32, 25, 26, 255), outline=(147, 106, 85, 220), width=3)
    draw.ellipse((1479, 148, 1518, 187), fill=(96, 67, 56, 255), outline=(173, 123, 97, 198), width=2)
    arm = [(1495, 169), (1492, 261), (1438, 420), (1356, 536)]
    draw.line([(x + 7, y + 8) for x, y in arm], fill=(3, 2, 3, 142), width=17, joint='curve')
    draw.line(arm, fill=(130, 101, 85, 255), width=13, joint='curve')
    draw.line([(x - 2, y - 2) for x, y in arm], fill=(199, 150, 113, 140), width=3, joint='curve')
    draw.polygon(((1364, 516), (1375, 525), (1354, 556), (1341, 550)), fill=(191, 136, 98, 255))
    draw.rounded_rectangle((956, 764, 1052, 783), 9, fill=(15, 12, 15, 235), outline=(130, 85, 64, 175), width=2)
    for index in range(3):
        x = 973 + index * 20
        draw.ellipse((x, 771, x + 5, 776), fill=(217, 139, 98, 208 if index == 0 else 63))
    for index in range(9):
        inset = index * 15
        draw.arc((-294 + inset, 468 + inset, 559 - inset, 1244 - inset), 238, 332,
                 fill=(142, 116, 130, 31 - index * 2), width=2)
    canvas.alpha_composite(details)
    return canvas.convert('RGB')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='New output directory')
    output = parser.parse_args().output
    output.mkdir()
    texture = vinyl_texture()
    texture.save(output / 'vinyl-black-red.webp', lossless=True, method=6)
    metadata = PngImagePlugin.PngInfo()
    metadata.add_text('Title', 'BiLiMusic Listening Desk')
    metadata.add_text('Source', 'Original procedural geometry rendered by generate-listening-artwork.py')
    welcome_artwork(texture).save(output / 'welcome-listening-desk.png', pnginfo=metadata, optimize=True)


if __name__ == '__main__':
    main()
