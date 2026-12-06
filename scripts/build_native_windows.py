"""Experimental native Windows runner; use after the standard source smoke test."""
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from app import __version__


def main():
    if os.name != 'nt':
        raise SystemExit('Run this on Windows with Visual Studio C++ desktop tools and Flutter available.')
    stage = ROOT / 'build' / 'native-source'
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    for name in ('app', 'assets'):
        shutil.copytree(ROOT / name, stage / name, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
    shutil.copy2(stage / 'assets' / 'logo.png', stage / 'assets' / 'icon.png')
    for name in ('main.py', 'pyproject.toml', 'README.md'):
        shutil.copy2(ROOT / name, stage / name)
    # A minimal stage avoids packing .venv, git data, backups or prior distribution files.
    output = ROOT / 'dist-native' / 'OniOnDLP'
    subprocess.run(['flet', 'build', 'windows', str(stage), '--project', 'oniondlp',
                    '--product', 'OniOnDLP', '--build-version', '.'.join((__version__.split('.') + ['0'] * 3)[:3]),
                    '--output', str(output), '--yes'], cwd=ROOT, check=True)
    executable = next((p for p in output.glob('*.exe') if p.stem.lower() == 'oniondlp'), None)
    if not executable:
        raise RuntimeError(f'Native executable not found in {output}')
    print('Native build:', executable)
    print('Test the whole output folder. Do not replace the stable installer until validated.')

if __name__ == '__main__':
    main()
