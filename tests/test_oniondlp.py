"""Regression tests for unified links, safe playlist folder and source wiring."""
import ast
import tempfile
import unittest
from pathlib import Path
from app.helpers import extract_urls, initial_media_mode
from app.filenames import playlist_folder

class OnionTests(unittest.TestCase):
    def test_mixed_links(self):
        links=extract_urls('https://www.youtube.com/watch?v=abc https://www.youtube.com/playlist?list=PL123 https://www.youtube.com/live/abc', 'auto')
        self.assertEqual([initial_media_mode(x) for x in links], ['video','playlist','stream'])
    def test_playlist_watch_url(self):
        self.assertEqual(extract_urls('https://www.youtube.com/watch?v=abc&list=PL123', 'auto'), ['https://www.youtube.com/playlist?list=PL123'])
    def test_playlist_folder(self):
        with tempfile.TemporaryDirectory() as root:
            p=playlist_folder(root,'My collection','https://example.com')
            self.assertEqual(p,Path(root).resolve()/'My collection')
            self.assertEqual(playlist_folder(root,'../name','https://example.com').parent, Path(root).resolve())
    def test_progress_does_not_rebuild_cards(self):
        source=Path(__file__).resolve().parents[1]/'app/ui.py'
        tree=ast.parse(source.read_text(encoding='utf-8'))
        node=next(n for n in ast.walk(tree) if isinstance(n,ast.AsyncFunctionDef) and n.name=='refresh_download_cards')
        text=ast.unparse(node)
        self.assertNotIn('refresh_video_list',text)
        self.assertIn('self.page.update(*changes)',text)

    def test_metadata_auto_detection(self):
        from app.core import _run_probe
        from unittest.mock import patch
        from types import SimpleNamespace
        import json
        cases = [
            ({'_type': 'playlist', 'title': 'Set', 'entries': [{'id': '1'}]}, 'playlist'),
            ({'id': '1', 'title': 'Clip', 'formats': [{'height': 720, 'vcodec': 'avc1'}]}, 'video'),
            ({'id': '1', 'title': 'Live', 'is_live': True, 'formats': [{'height': 720, 'vcodec': 'avc1'}]}, 'stream'),
        ]
        for payload, expected in cases:
            with self.subTest(expected=expected), patch('app.core.cli_exe', return_value='yt-dlp'), \
                patch('app.core.load_settings', return_value={}), patch('app.core.js_args', return_value=[]), \
                patch('app.core.tool_env', return_value={}), patch('app.core.subprocess.run',
                    return_value=SimpleNamespace(returncode=0, stdout=json.dumps(payload), stderr='')) as run:
                result=_run_probe('https://www.youtube.com/watch?v=abc', None)
                self.assertEqual(result['mode'],expected)
                self.assertEqual(run.call_count,1)
                self.assertIn('--flat-playlist',run.call_args.args[0])

    def test_playlist_path_blocks_symlink_escape(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as elsewhere:
            p=Path(root)/'Collection'
            try:
                p.symlink_to(elsewhere,target_is_directory=True)
            except OSError:
                self.skipTest('symlink creation requires privileges')
            with self.assertRaises(ValueError):
                playlist_folder(root,'Collection','https://example.com')

    def test_batch_filters_only_selected_types(self):
        import asyncio
        from types import SimpleNamespace
        from unittest.mock import AsyncMock, Mock
        from app.models import MediaItem
        from app.formats import available_formats, quality_choices
        from app.helpers import can_download, source_name
        source=Path(__file__).resolve().parents[1]/'app/ui.py'
        tree=ast.parse(source.read_text(encoding='utf-8'))
        node=next(n for n in ast.walk(tree) if isinstance(n,ast.AsyncFunctionDef) and n.name=='_download_all')
        scope=dict(asyncio=asyncio,available_formats=available_formats,quality_choices=quality_choices,
                   can_download=can_download,source_name=source_name)
        exec(compile(ast.fix_missing_locations(ast.Module(body=[node],type_ignores=[])),str(source),'exec'),scope)
        a=MediaItem(url='https://www.youtube.com/watch?v=abc',mode='video',status='Ready')
        b=MediaItem(url='https://www.youtube.com/playlist?list=PL123',mode='playlist',status='Ready')
        c=MediaItem(url='https://www.youtube.com/live/abc',mode='stream',status='Ready')
        ui=SimpleNamespace(items={x.id:x for x in (a,b,c)},commit_pending_name=Mock(),
            _input_revision=0,_parse_input_after_delay=AsyncMock(),preview_tasks={},batch_mode='shared',
            batch_types={'playlist','stream'},shared_kind='mp3',shared_quality=192,check_cut=Mock(return_value=(None,None)),
            folder_for_batch=AsyncMock(return_value='downloads'),notice=Mock(),refresh_video_list=Mock(),
            download_one=AsyncMock())
        asyncio.run(scope['_download_all'](ui))
        self.assertEqual([call.args for call in ui.download_one.await_args_list],
                         [(b,192,'downloads','mp3'),(c,192,'downloads','mp3')])
