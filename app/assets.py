import os
from pathlib import Path


def asset_dir():
    return Path(os.environ.get('FLET_ASSETS_DIR', str(Path(__file__).resolve().parents[1] / 'assets')))


def available_fonts():
    fonts = {
        'Inter': 'fonts/Inter-Regular.otf',
        'Inter Medium': 'fonts/Inter-Medium.otf',
        'Inter SemiBold': 'fonts/Inter-SemiBold.otf',
    }
    # No need to crash just because the custom font isn't there.
    return {name: path for name, path in fonts.items() if (asset_dir() / path).is_file()}
