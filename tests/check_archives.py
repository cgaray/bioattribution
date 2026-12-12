"""Compare both release downloads without extracting them to disk."""

from pathlib import Path
import sys
import tarfile
import zipfile


def check_archives(base):
    with tarfile.open(f"{base}.tar.gz") as tar, zipfile.ZipFile(f"{base}.zip") as archive:
        remaining = [entry.filename for entry in archive.infolist() if not entry.is_dir()]
        if len(set(remaining)) != len(remaining):
            raise ValueError("Duplicate ZIP entries")
        names = set(remaining)
        if f"{base.name}/VERSION" not in names:
            raise ValueError("Missing VERSION")
        for member in tar:
            if member.isdir():
                continue
            if not member.isfile() or member.name not in names:
                raise ValueError(f"Unexpected tar entry: {member.name}")
            names.remove(member.name)
            if tar.extractfile(member).read() != archive.read(member.name):
                raise ValueError(f"Different contents: {member.name}")
        if names:
            raise ValueError(f"Only in ZIP: {sorted(names)}")


if __name__ == "__main__":
    check_archives(Path(sys.argv[1]))
