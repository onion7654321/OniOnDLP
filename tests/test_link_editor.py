import ast
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock

SOURCE = Path(__file__).resolve().parents[1] / 'app/ui.py'


def ui_methods(*names):
    tree = ast.parse(SOURCE.read_text(encoding='utf-8'))
    cls = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'VocaflopUI')
    cls.body = [n for n in cls.body if getattr(n, 'name', None) in names]
    scope = {}
    exec(compile(ast.fix_missing_locations(ast.Module(body=[cls], type_ignores=[])), str(SOURCE), 'exec'), scope)
    return scope['VocaflopUI']()


class LinkEditorTests(unittest.IsolatedAsyncioTestCase):
    def make_ui(self, value, selection=None):
        ui = ui_methods('link_selection', 'copy_link_text', 'paste_link_text')
        ui.url_input = SimpleNamespace(value=value, selection=selection, update=Mock())
        ui.clipboard = SimpleNamespace(get=AsyncMock(return_value='new'), set=AsyncMock())
        ui.on_urls_changed = Mock()
        return ui

    async def test_copy_selected_text(self):
        ui = self.make_ui('a😀bc', SimpleNamespace(base_offset=1, extent_offset=3))
        await ui.copy_link_text(ui.url_input)
        ui.clipboard.set.assert_awaited_once_with('😀')

    async def test_paste_replaces_selection(self):
        ui = self.make_ui('a😀bc', SimpleNamespace(base_offset=1, extent_offset=3))
        await ui.paste_link_text(ui.url_input)
        self.assertEqual(ui.url_input.value, 'anewbc')
        ui.on_urls_changed.assert_called_once()

    async def test_paste_without_selection_support(self):
        ui = self.make_ui('old')
        await ui.paste_link_text(ui.url_input)
        self.assertEqual(ui.url_input.value, 'old\nnew')
        ui.on_urls_changed.assert_called_once()

    async def test_copy_without_selection_support(self):
        ui = self.make_ui('old')
        await ui.copy_link_text(ui.url_input)
        ui.clipboard.set.assert_awaited_once_with('old')
