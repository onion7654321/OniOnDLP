import io
import json
import unittest
from urllib.error import HTTPError
from unittest.mock import patch
from app.core import check_github_app_update


class DistributionTests(unittest.TestCase):
    @patch('app.platforms.architecture', return_value='x64')
    @patch('app.platforms.system', return_value='Windows')
    @patch('app.core.urllib.request.urlopen')
    def test_release_update(self, request, system, arch):
        name = 'OniOnDLP-9.0.0-Windows-x64-Setup.exe'
        release = {'tag_name': 'v9.0.0', 'assets': [{'name': name}, {'name': 'SHA256SUMS.txt'}]}
        request.side_effect = [io.BytesIO(json.dumps(release).encode()), io.BytesIO(f'{"a" * 64}  {name}\n'.encode())]
        result = check_github_app_update()
        self.assertEqual(result['sha256'], 'a' * 64)
        self.assertTrue(result['url'].endswith(name))

    @patch('app.core.urllib.request.urlopen')
    def test_prerelease_ignored(self, request):
        request.return_value = io.BytesIO(b'{"tag_name":"v9.0.0","prerelease":true}')
        self.assertIsNone(check_github_app_update())

    @patch('app.core.urllib.request.urlopen')
    def test_new_repo_has_no_release(self, request):
        request.side_effect = HTTPError('https://api.github.com/', 404, 'Not found', {}, None)
        self.assertIsNone(check_github_app_update())

    @patch('app.core.urllib.request.urlopen')
    def test_custom_repo(self, request):
        request.return_value = io.BytesIO(b'{"tag_name":"v0.0.1"}')
        with patch.dict('os.environ', {'ONIONDLP_REPOSITORY': 'someone/new-app'}):
            self.assertIsNone(check_github_app_update())
        self.assertEqual(request.call_args.args[0].full_url,
                         'https://api.github.com/repos/someone/new-app/releases/latest')
