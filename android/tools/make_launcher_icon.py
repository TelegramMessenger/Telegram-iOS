#!/usr/bin/env python3
"""Builds the Android launcher icon from the iOS app icon.

The iOS icon is a blue disc with the paper plane on white
(`Telegram/Telegram-iOS/AppIcons.xcassets/BlueIcon.appiconset/Icon1@180x180.png`),
and the adaptive icon is that disc over a white background, so the launcher icon is the
same artwork at every size, not a look-alike.

Needs no image library: the PNG is decoded and re-encoded here.
Usage: python android/tools/make_launcher_icon.py
"""
import os
import struct
import sys
import zlib

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(
    REPO, "Telegram/Telegram-iOS/AppIcons.xcassets/BlueIcon.appiconset/Icon1@180x180.png"
)
RES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "app/src/main/res")

DENSITIES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}

# An adaptive icon's 108dp layer is masked to 72dp. The iOS artwork is a disc 156/180 of
# its square, so the square is drawn at 0.72 / 0.867 = 0.83 of the layer to have the disc
# fill the mask the way the legacy icon fills its square.
ADAPTIVE_LAYER = 2.25
DISC_TO_SQUARE = 156.0 / 180.0
SQUARE_IN_LAYER = 0.72 / DISC_TO_SQUARE


def read_png(path):
    data = open(path, "rb").read()
    pos, idat, width, height = 8, bytearray(), 0, 0
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
            if depth != 8 or colour != 2 or interlace != 0:
                raise ValueError("expected an 8-bit RGB PNG, got depth %d colour %d" % (depth, colour))
        elif kind == b"IDAT":
            idat += chunk
        elif kind == b"IEND":
            break
        pos += 12 + length
    raw = zlib.decompress(bytes(idat))
    stride = width * 3
    out = bytearray(stride * height)
    previous = bytearray(stride)
    offset = 0
    for y in range(height):
        filter_type = raw[offset]
        offset += 1
        line = bytearray(raw[offset:offset + stride])
        offset += stride
        if filter_type == 1:
            for x in range(3, stride):
                line[x] = (line[x] + line[x - 3]) & 0xFF
        elif filter_type == 2:
            for x in range(stride):
                line[x] = (line[x] + previous[x]) & 0xFF
        elif filter_type == 3:
            for x in range(stride):
                left = line[x - 3] if x >= 3 else 0
                line[x] = (line[x] + ((left + previous[x]) >> 1)) & 0xFF
        elif filter_type == 4:
            for x in range(stride):
                left = line[x - 3] if x >= 3 else 0
                up = previous[x]
                up_left = previous[x - 3] if x >= 3 else 0
                p = left + up - up_left
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - up_left)
                pred = left if (pa <= pb and pa <= pc) else (up if pb <= pc else up_left)
                line[x] = (line[x] + pred) & 0xFF
        elif filter_type != 0:
            raise ValueError("bad PNG filter %d" % filter_type)
        out[y * stride:(y + 1) * stride] = line
        previous = line
    return width, height, out


def resize(width, height, pixels, size):
    """Box-filter downscale (and bilinear-ish upscale) to `size` x `size`."""
    out = bytearray(size * size * 3)
    for y in range(size):
        y0 = y * height / size
        y1 = (y + 1) * height / size
        for x in range(size):
            x0 = x * width / size
            x1 = (x + 1) * width / size
            totals = [0, 0, 0]
            weight = 0.0
            for sy in range(int(y0), max(int(y0) + 1, int(y1 + 0.999))):
                if sy >= height:
                    break
                for sx in range(int(x0), max(int(x0) + 1, int(x1 + 0.999))):
                    if sx >= width:
                        break
                    o = (sy * width + sx) * 3
                    area = 1.0
                    weight += area
                    totals[0] += pixels[o] * area
                    totals[1] += pixels[o + 1] * area
                    totals[2] += pixels[o + 2] * area
            o = (y * size + x) * 3
            for c in range(3):
                out[o + c] = int(round(totals[c] / weight)) if weight else 0
    return out


def write_png(path, size, pixels):
    raw = bytearray()
    stride = size * 3
    for y in range(size):
        raw.append(0)
        raw += pixels[y * stride:(y + 1) * stride]
    def chunk(kind, payload):
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF))
    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", header))
        f.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        f.write(chunk(b"IEND", b""))


def main():
    if not os.path.exists(SOURCE):
        print("missing: %s" % SOURCE, file=sys.stderr)
        return 1
    width, height, pixels = read_png(SOURCE)
    for density, size in DENSITIES.items():
        folder = os.path.join(RES, "mipmap-" + density)
        os.makedirs(folder, exist_ok=True)
        write_png(os.path.join(folder, "ic_launcher.png"), size, resize(width, height, pixels, size))
        layered = int(round(size * ADAPTIVE_LAYER))
        inner = int(round(layered * SQUARE_IN_LAYER))
        art = resize(width, height, pixels, inner)
        # Centred on the layer: the rest of the square is white, as the artwork's is.
        foreground = bytearray(b"\xff" * (layered * layered * 3))
        margin = (layered - inner) // 2
        for y in range(inner):
            start = ((margin + y) * layered + margin) * 3
            foreground[start:start + inner * 3] = art[y * inner * 3:(y + 1) * inner * 3]
        write_png(os.path.join(folder, "ic_launcher_foreground.png"), layered, bytes(foreground))
        print("mipmap-%s: %dpx icon, %dpx adaptive layer" % (density, size, layered))
    return 0


if __name__ == "__main__":
    sys.exit(main())
