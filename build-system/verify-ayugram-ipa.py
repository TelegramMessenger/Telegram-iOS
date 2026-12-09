"""Reject a missing, corrupt, misbranded or simulator IPA before publishing it."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import zipfile


def verify(path):
    with zipfile.ZipFile(path) as archive:
        bad = archive.testzip()
        if bad:
            raise ValueError(f'Corrupt ZIP member: {bad}')
        infos = [name for name in archive.namelist() if name.startswith('Payload/') and name.count('/') == 2 and name.endswith('.app/Info.plist')]
        if len(infos) != 1:
            raise ValueError('Expected exactly one main Payload/*.app/Info.plist')
        info = plistlib.loads(archive.read(infos[0]))
        if info.get('CFBundleDisplayName') != 'AyuGram':
            raise ValueError('Wrong app display name')
        if info.get('CFBundleIdentifier') != 'app.ayugram.ios':
            raise ValueError('Wrong bundle identifier')
        executable = info.get('CFBundleExecutable', '')
        if not executable or '/' in executable or executable in ('.', '..'):
            raise ValueError('Invalid main executable name')
        binary = archive.read(infos[0].rsplit('/', 1)[0] + '/' + executable)
        offset = 0
        if binary[:4] == b'\xca\xfe\xba\xbe':
            count = struct.unpack_from('>I', binary, 4)[0]
            for index in range(count):
                cpu, _, start, size, _ = struct.unpack_from('>IIIII', binary, 8 + index * 20)
                if cpu == 0x0100000C:
                    if start + size > len(binary):
                        raise ValueError('Truncated arm64 slice')
                    offset = start
                    break
            else:
                raise ValueError('No arm64 slice')
        if binary[offset:offset + 4] != b'\xcf\xfa\xed\xfe':
            raise ValueError('Main executable is not a 64-bit little-endian Mach-O')
        _, cpu, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from('<8I', binary, offset)
        if cpu != 0x0100000C:
            raise ValueError('Main executable is not arm64')
        end = offset + 32 + sizeofcmds
        if end > len(binary):
            raise ValueError('Truncated Mach-O load commands')
        position = offset + 32
        platform = None
        for _ in range(ncmds):
            if position + 8 > end:
                raise ValueError('Truncated Mach-O load command')
            command, size = struct.unpack_from('<II', binary, position)
            if size < 8 or position + size > end:
                raise ValueError('Invalid Mach-O load command')
            if command == 0x32 and size >= 24:  # LC_BUILD_VERSION
                platform = struct.unpack_from('<I', binary, position + 8)[0]
            position += size
        if platform != 2:  # PLATFORM_IOS, not PLATFORM_IOSSIMULATOR (7)
            raise ValueError(f'Expected an iPhone device build, found platform {platform}')
    digest = hashlib.sha256()
    with Path(path).open('rb') as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b''):
            digest.update(chunk)
    return {
        'name': info['CFBundleDisplayName'], 'bundle_id': info['CFBundleIdentifier'],
        'version': info.get('CFBundleShortVersionString'), 'build': info.get('CFBundleVersion'),
        'architecture': 'arm64', 'platform': 'iOS device',
        'sha256': digest.hexdigest(),
        'signing': 'Requires re-signing with ESign/LCSign',
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa')
    parser.add_argument('--output')
    args = parser.parse_args()
    try:
        result = verify(args.ipa)
    except (ValueError, OSError, KeyError, struct.error, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        raise SystemExit(f'IPA validation failed: {error}')
    text = json.dumps(result, indent=2)
    if args.output:
        Path(args.output).write_text(text + '\n')
    print(text)
