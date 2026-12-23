"""Ad-hoc sign a thin arm64 Mach-O executable with entitlements.

Sideloading tools (SideStore, AltStore, ESign, LiveContainer) re-sign every binary, but they take the
app's entitlements, such as the App Group the widget needs, from the existing signature. Release
stripping regenerates signatures without entitlements, so packaging signs the app and its extensions
last with this script. The result is a valid ad-hoc signature: SHA-256 CodeDirectory, empty
requirements, XML and DER entitlements.
"""
import hashlib
import plistlib
import struct

PAGE = 4096
LC_CODE_SIGNATURE = 0x1D
LC_SEGMENT_64 = 0x19
MH_EXECUTE = 2


def _align(value, alignment):
    return (value + alignment - 1) // alignment * alignment


def _commands(data):
    magic, _, _, filetype, count, size = struct.unpack_from("<IiiIII", data, 0)
    if magic != 0xFEEDFACF:
        raise ValueError("Expected a thin 64-bit Mach-O binary")
    offset, result = 32, []
    for _ in range(count):
        command, length = struct.unpack_from("<II", data, offset)
        result.append((command, offset, length))
        offset += length
    return filetype, size, result


def _segment(data, commands, name):
    for command, offset, _ in commands:
        if command == LC_SEGMENT_64 and data[offset + 8:offset + 24].rstrip(b"\0") == name:
            return offset
    raise ValueError(f"Missing {name.decode()} segment")


def _header_space(data, commands, size):
    first = min(
        (struct.unpack_from("<I", data, offset + 72 + index * 80 + 48)[0]
         for command, offset, _ in commands if command == LC_SEGMENT_64
         for index in range(struct.unpack_from("<I", data, offset + 64)[0])
         if struct.unpack_from("<I", data, offset + 72 + index * 80 + 48)[0]),
        default=0)
    return first - (32 + size)


def _der(value):
    def element(tag, body):
        length = len(body)
        if length < 0x80:
            return bytes([tag, length]) + body
        encoded = length.to_bytes((length.bit_length() + 7) // 8, "big")
        return bytes([tag, 0x80 | len(encoded)]) + encoded + body

    def encode(item):
        if isinstance(item, bool):
            return element(0x01, b"\xff" if item else b"\x00")
        if isinstance(item, int):
            return element(0x02, item.to_bytes(max(1, (item.bit_length() + 8) // 8), "big", signed=True))
        if isinstance(item, str):
            return element(0x0C, item.encode())
        if isinstance(item, list):
            return element(0x30, b"".join(encode(entry) for entry in item))
        if isinstance(item, dict):
            pairs = b"".join(
                element(0x30, encode(key) + encode(item[key])) for key in sorted(item))
            return element(0xB0, pairs)
        raise ValueError(f"Unsupported entitlement value: {item!r}")

    # Apple's DER entitlements: [APPLICATION 16] { INTEGER 1, [CONTEXT 16] dictionary }
    return element(0x70, element(0x02, b"\x01") + encode(value))


def _blob(magic, body):
    return struct.pack(">II", magic, 8 + len(body)) + body


def remove_signature(data):
    """Returns the binary without its code signature and LC_CODE_SIGNATURE command."""
    data = bytearray(data)
    _, size, commands = _commands(data)
    for command, offset, length in commands:
        if command != LC_CODE_SIGNATURE:
            continue
        signature_offset = struct.unpack_from("<I", data, offset + 8)[0]
        end = 32 + size
        data[offset:end] = data[offset + length:end] + bytes(length)
        struct.pack_into("<II", data, 16, len(commands) - 1, size - length)
        del data[signature_offset:]
        _, _, commands = _commands(data)
        linkedit = _segment(data, commands, b"__LINKEDIT")
        file_offset = struct.unpack_from("<Q", data, linkedit + 40)[0]
        struct.pack_into("<Q", data, linkedit + 48, len(data) - file_offset)
        break
    return bytes(data)


def sign(data, identifier, entitlements, info_plist=None):
    """Signs `data`. `entitlements` is a dictionary; `info_plist` is the bundle's Info.plist bytes."""
    data = bytearray(remove_signature(data))
    filetype, size, commands = _commands(data)
    if _header_space(data, commands, size) < 16:
        raise ValueError("No room in the Mach-O header for a code signature")
    count = len(commands)
    struct.pack_into("<II", data, 16, count + 1, size + 16)
    command_offset = 32 + size

    data += bytes(_align(len(data), 16) - len(data))
    code_limit = len(data)
    code_slots = (code_limit + PAGE - 1) // PAGE

    entitlements_xml = plistlib.dumps(entitlements, fmt=plistlib.FMT_XML)
    requirements = _blob(0xFADE0C01, struct.pack(">I", 0))
    entitlements_blob = _blob(0xFADE7171, entitlements_xml)
    der_blob = _blob(0xFADE7172, _der(entitlements))

    ident = identifier.encode() + b"\0"
    special_slots = 7
    header_size = 88
    hash_offset = header_size + len(ident) + special_slots * 32
    directory_size = hash_offset + code_slots * 32
    blobs = [(0, directory_size), (2, len(requirements)), (5, len(entitlements_blob)), (7, len(der_blob))]
    superblob_size = 12 + 8 * len(blobs) + sum(length for _, length in blobs)
    signature_size = _align(superblob_size, 16)

    struct.pack_into("<IIII", data, command_offset, LC_CODE_SIGNATURE, 16, code_limit, signature_size)
    _, _, commands = _commands(data)
    linkedit = _segment(data, commands, b"__LINKEDIT")
    file_offset = struct.unpack_from("<Q", data, linkedit + 40)[0]
    struct.pack_into("<Q", data, linkedit + 48, code_limit + signature_size - file_offset)
    struct.pack_into("<Q", data, linkedit + 32, _align(code_limit + signature_size - file_offset, 0x4000))
    text = _segment(data, commands, b"__TEXT")
    text_offset, text_size = struct.unpack_from("<QQ", data, text + 40)

    special = [b"\0" * 32] * special_slots  # index 0 is slot -7, index 6 is slot -1
    special[6] = hashlib.sha256(info_plist).digest() if info_plist else b"\0" * 32
    special[5] = hashlib.sha256(requirements).digest()
    special[2] = hashlib.sha256(entitlements_blob).digest()
    special[0] = hashlib.sha256(der_blob).digest()
    code = b"".join(hashlib.sha256(data[index:min(index + PAGE, code_limit)]).digest()
                    for index in range(0, code_limit, PAGE))

    directory = struct.pack(
        ">IIIIIIIIIBBBBIIIIQQQQ",
        0xFADE0C02, directory_size, 0x20400, 0x2, hash_offset, header_size, special_slots, code_slots,
        code_limit, 32, 2, 0, 12, 0, 0, 0, 0, 0, text_offset, text_size,
        1 if filetype == MH_EXECUTE else 0) + ident + b"".join(special) + code
    assert len(directory) == directory_size

    index, contents, position = b"", b"", 12 + 8 * len(blobs)
    for (kind, _), blob in zip(blobs, [directory, requirements, entitlements_blob, der_blob]):
        index += struct.pack(">II", kind, position)
        contents += blob
        position += len(blob)
    superblob = struct.pack(">III", 0xFADE0CC0, superblob_size, len(blobs)) + index + contents
    return bytes(data + superblob + bytes(signature_size - superblob_size))


def signed_entitlements(data):
    """Returns the XML entitlements in a binary's signature, or None."""
    _, _, commands = _commands(data)
    for command, offset, _ in commands:
        if command != LC_CODE_SIGNATURE:
            continue
        position, _ = struct.unpack_from("<II", data, offset + 8)
        _, _, count = struct.unpack_from(">III", data, position)
        for index in range(count):
            kind, location = struct.unpack_from(">II", data, position + 12 + index * 8)
            if kind == 5:
                magic, length = struct.unpack_from(">II", data, position + location)
                return plistlib.loads(bytes(data[position + location + 8:position + location + length]))
    return None


def verify_signature(data):
    """Checks every page hash and special-slot hash of a signature produced by `sign`."""
    _, _, commands = _commands(data)
    signature = next(offset for command, offset, _ in commands if command == LC_CODE_SIGNATURE)
    position = struct.unpack_from("<I", data, signature + 8)[0]
    _, _, count = struct.unpack_from(">III", data, position)
    blobs = {}
    for index in range(count):
        kind, location = struct.unpack_from(">II", data, position + 12 + index * 8)
        length = struct.unpack_from(">I", data, position + location + 4)[0]
        blobs[kind] = data[position + location:position + location + length]
    directory = blobs[0]
    hash_offset, _, special_slots, code_slots, code_limit = struct.unpack_from(">IIIII", directory, 16)
    if code_limit != position:
        raise ValueError("Code limit does not end at the signature")
    for slot in range(code_slots):
        start = slot * PAGE
        expected = hashlib.sha256(data[start:min(start + PAGE, code_limit)]).digest()
        if directory[hash_offset + slot * 32:hash_offset + slot * 32 + 32] != expected:
            raise ValueError(f"Page {slot} hash mismatch")
    for slot, kind in ((2, 2), (5, 5), (7, 7)):
        stored = directory[hash_offset - slot * 32:hash_offset - (slot - 1) * 32]
        if stored != hashlib.sha256(blobs[kind]).digest():
            raise ValueError(f"Special slot -{slot} hash mismatch")
