import ast
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock
from app.clipboard_history import append_missing_links, watch_history
from app.helpers import media_type_label


class BatchAndLabelTests(unittest.TestCase):
    def test_audio_badge_does_not_change_engine_mode(self):
        self.assertEqual(media_type_label('https://soundcloud.com/a/b', 'video'), 'AUDIO · SoundCloud')
        self.assertEqual(media_type_label('https://soundcloud.com/a/sets/b', 'playlist'), 'PLAYLIST · SoundCloud')
        self.assertEqual(media_type_label('https://youtu.be/a', 'video'), 'VIDEO · YouTube')

    def test_batch_button_only_in_all(self):
        source = Path(__file__).resolve().parents[1] / 'app/ui.py'
        tree = ast.parse(source.read_text(encoding='utf-8'))
        batch = next(n for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name == 'batch_controls')
        parents = {child: parent for parent in ast.walk(batch) for child in ast.iter_child_nodes(parent)}
        button = next(n for n in ast.walk(batch) if isinstance(n, ast.Call)
                      and any(k.arg == 'content' and isinstance(k.value, ast.Constant)
                              and k.value.value == 'Download' for k in n.keywords))
        while button in parents and not isinstance(button, ast.If):
            button = parents[button]
        self.assertIsInstance(button, ast.If)
        self.assertEqual(ast.unparse(button.test), "self.batch_mode == 'shared'")

    def test_append_only_missing_links(self):
        old = 'https://youtu.be/a'
        self.assertEqual(append_missing_links(old, 'https://youtu.be/a https://youtu.be/b'), old+'\nhttps://youtu.be/b')
        self.assertEqual(append_missing_links(old, old), old)
        self.assertEqual(append_missing_links(old, 'unrelated text'), old)


class ClipboardHistoryTests(unittest.IsolatedAsyncioTestCase):
    async def simulate(self, events, text='https://youtu.be/b'):
        state = SimpleNamespace(t=0.0, idx=0)
        field = SimpleNamespace(value='https://youtu.be/a')
        api = SimpleNamespace(
            foreground=lambda: events[state.idx][0],
            app_window=lambda hwnd: hwnd == 1,
            sequence=lambda: events[state.idx][1],
            shortcut_down=lambda: events[state.idx][2],
            history_window=lambda hwnd: hwnd == 2,
            system_input_window=lambda hwnd: hwnd == 2,
        )
        clipboard = SimpleNamespace(get=AsyncMock(return_value=text))
        def apply(_, value):
            field.value = value
        apply = Mock(side_effect=apply)
        async def sleep(delay):
            state.t += delay
            if state.idx + 1 < len(events):
                state.idx += 1
                if len(events[state.idx]) > 3 and events[state.idx][3]:
                    field.value += '\n'+text
            else:
                state.idx = len(events)-1
        await watch_history(field, clipboard, lambda: state.t < 1.5,
                            lambda: api.foreground() == 1, apply, api,
                            sleep=sleep, clock=lambda: state.t)
        return field, clipboard, apply

    async def test_history_selection_fills_missing_paste(self):
        field, clipboard, apply = await self.simulate([(1, 10, False), (1, 10, True), (2, 10, False), (1, 11, False)])
        self.assertEqual(field.value, 'https://youtu.be/a\nhttps://youtu.be/b')
        clipboard.get.assert_awaited_once()
        apply.assert_called_once()

    async def test_native_paste_not_duplicated(self):
        field, clipboard, apply = await self.simulate([(1, 10, False), (1, 10, True), (2, 10, False), (1, 11, False, True)])
        self.assertEqual(field.value.count('https://youtu.be/b'), 1)
        apply.assert_not_called()

    async def test_regular_clipboard_change_not_pasted(self):
        _, clipboard, apply = await self.simulate([(1, 10, False), (1, 11, False)])
        clipboard.get.assert_not_called()
        apply.assert_not_called()

    async def test_other_window_aborts_pending_paste(self):
        _, clipboard, apply = await self.simulate([(1, 10, False), (1, 10, True), (3, 11, False), (1, 11, False)])
        clipboard.get.assert_not_called()
        apply.assert_not_called()

    async def test_cancel_flyout_does_not_paste(self):
        _, clipboard, apply = await self.simulate([(1, 10, False), (1, 10, True), (2, 10, False), (1, 10, False)])
        clipboard.get.assert_not_called()
        apply.assert_not_called()
