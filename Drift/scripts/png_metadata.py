#!/usr/bin/env python3
"""Read PNG display dimensions without changing native screenshot pixels or bytes."""
import struct


def _exif_orientation(data):
    if data.startswith(b"Exif\0\0"):
        data = data[6:]
    if len(data) < 8 or data[:2] not in (b"II", b"MM"):
        raise ValueError("Invalid screenshot EXIF header")
    order = "<" if data[:2] == b"II" else ">"
    if struct.unpack_from(order + "H", data, 2)[0] != 42:
        raise ValueError("Invalid screenshot TIFF marker")
    directory = struct.unpack_from(order + "I", data, 4)[0]
    if directory + 2 > len(data):
        raise ValueError("Truncated screenshot EXIF directory")
    count = struct.unpack_from(order + "H", data, directory)[0]
    for index in range(count):
        entry = directory + 2 + index * 12
        if entry + 12 > len(data):
            raise ValueError("Truncated screenshot EXIF entry")
        tag, kind, amount = struct.unpack_from(order + "HHI", data, entry)
        if tag == 274:
            if kind != 3 or amount != 1:
                raise ValueError("Invalid screenshot EXIF orientation type")
            orientation = struct.unpack_from(order + "H", data, entry + 8)[0]
            if orientation not in range(1, 9):
                raise ValueError("Invalid screenshot EXIF orientation value")
            return orientation
    return 1


def png_dimensions(data):
    """Return raw pixels and effective dimensions after standard EXIF orientation."""
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("Invalid screenshot PNG")
    raw_width, raw_height = struct.unpack_from(">II", data, 16)
    orientation = 1
    offset = 8
    while offset + 12 <= len(data):
        size = struct.unpack_from(">I", data, offset)[0]
        end = offset + size + 12
        if end > len(data):
            raise ValueError("Truncated screenshot PNG chunk")
        kind = data[offset + 4:offset + 8]
        if kind == b"eXIf":
            orientation = _exif_orientation(data[offset + 8:offset + 8 + size])
        if kind == b"IEND":
            break
        offset = end
    width, height = (raw_height, raw_width) if orientation in (5, 6, 7, 8) else (raw_width, raw_height)
    return {"width": width, "height": height, "rawWidth": raw_width,
            "rawHeight": raw_height, "exifOrientation": orientation}
