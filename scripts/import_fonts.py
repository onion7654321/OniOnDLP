"""Install the three Inter faces from a local Font.zip."""
import argparse
import zipfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
NAMES = ('Inter-Regular.otf', 'Inter-Medium.otf', 'Inter-SemiBold.otf')


def import_fonts(source, target):
    target.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(source) as archive:
        entries = {PurePosixPath(name).name: name for name in archive.namelist()}
        missing = [name for name in NAMES if name not in entries]
        if missing:
            raise ValueError('Missing fonts: ' + ', '.join(missing))
        data = {name: archive.read(entries[name]) for name in NAMES}
        if any(not blob.startswith(b'OTTO') for blob in data.values()):
            raise ValueError('Expected OpenType font files.')
        for name, blob in data.items():
            (target / name).write_bytes(blob)
            print('Installed:', name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('zip', type=Path, nargs='?', default=ROOT / 'Font.zip')
    args = parser.parse_args()
    import_fonts(args.zip, ROOT / 'assets' / 'fonts')
