"""Compatibility entry point for the former script path."""

from pathlib import Path
from runpy import run_path

if __name__ == '__main__':
    run_path(str(Path(__file__).with_name('tools') / Path(__file__).name), run_name='__main__')
