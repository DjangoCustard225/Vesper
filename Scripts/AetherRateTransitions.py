"""Small, fail-closed rate-transition patch for checksum-pinned AetherEngine 7.83.1.

The software path's clock patch (AudioOutput.setRate) was retired with 7.75.0: upstream now skips a
repeated rate and reads and sets the synchronizer time together under its lock, after which it logs.
"""
from pathlib import Path


PATCHES = [
    (
        "Sources/AetherEngine/Native/NativeAVPlayerHost.swift",
        """        if value != 0 { avPlayer.defaultRate = value }
        avPlayer.rate = value
""",
        """        if value != 0, avPlayer.defaultRate != value { avPlayer.defaultRate = value }
        // Finlay: an in-flight speed change should consume the existing buffer immediately.
        // Keep AVPlayer's normal waiting policy for startup, resume and genuine starvation.
        if value > 0, avPlayer.timeControlStatus == .playing,
           avPlayer.currentItem?.status == .readyToPlay {
            guard avPlayer.rate != value else { return }
            avPlayer.playImmediately(atRate: value)
        } else {
            avPlayer.rate = value
        }
""",
    ),
]


def apply_rate_patches(destination: Path):
    # Validate every replacement before writing any. A dependency update must be reviewed,
    # not silently patched with offsets or an approximate match. Cache hits are idempotent.
    pending = []
    for relative, before, after in PATCHES:
        path = destination / relative
        contents = path.read_text()
        if contents.count(after) == 1 and before not in contents:
            continue
        if contents.count(before) != 1 or after in contents:
            raise RuntimeError(f"Aether rate patch no longer matches {relative}; review the pinned source.")
        pending.append((path, contents.replace(before, after, 1)))
    for path, contents in pending:
        path.write_text(contents)
