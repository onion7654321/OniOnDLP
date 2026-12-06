import flet as ft
from app.assets import asset_dir
from app.ui import main

if __name__ == '__main__':
    ft.run(main, assets_dir=str(asset_dir()))
