import ast
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / 'app' / 'ui.py'


class CompactUiTests(unittest.TestCase):
    def setUp(self):
        tree = ast.parse(SOURCE.read_text(encoding='utf-8'))
        cls = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'VocaflopUI')
        self.methods = {n.name: n for n in cls.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}

    def test_batch_filters_use_small_inter_labels(self):
        calls = [n for n in ast.walk(self.methods['batch_controls']) if isinstance(n, ast.Call)]
        checkbox = next(n for n in calls if isinstance(n.func, ast.Attribute) and n.func.attr == 'Checkbox')
        kw = {k.arg: k.value for k in checkbox.keywords}
        style = {k.arg: k.value for k in kw['label_style'].keywords}
        self.assertEqual(style['size'].value, 12)
        self.assertEqual(style['font_family'].attr, 'font_regular')
        self.assertEqual(kw['visual_density'].attr, 'COMPACT')
        self.assertTrue({'width', 'height', 'scale', 'expand'}.isdisjoint(kw))

    def test_download_options_uses_settings_icon(self):
        assignment = next(n for n in ast.walk(self.methods['render_downloads'])
                          if isinstance(n, ast.Assign) and any(isinstance(t, ast.Attribute)
                          and t.attr == 'download_options_button' for t in n.targets))
        icon = next(k.value for k in assignment.value.keywords if k.arg == 'icon')
        self.assertEqual(icon.attr, 'SETTINGS_OUTLINED')

    def test_remove_is_before_collapse(self):
        row = self.methods['card_corner_actions'].body[0].value
        kw = {k.arg: k.value for k in row.keywords}
        self.assertEqual(kw['spacing'].value, 16)
        remove, collapse = kw['controls'].elts
        self.assertEqual(next(k.value for k in collapse.keywords if k.arg == 'icon').orelse.attr, 'EXPAND_LESS')
        self.assertEqual(next(k.value for k in remove.keywords if k.arg == 'icon').attr, 'CLOSE')
        color = next(k.value for k in remove.keywords if k.arg == 'icon_color')
        self.assertEqual(color.func.attr, 'neutral_button_fg')

    def test_full_editor_uses_native_paste(self):
        calls = [n for n in ast.walk(self.methods['expand_urls']) if isinstance(n, ast.Call)]
        field = next(n for n in calls if isinstance(n.func, ast.Attribute) and n.func.attr == 'TextField')
        self.assertNotIn('on_click', {k.arg for k in field.keywords})
