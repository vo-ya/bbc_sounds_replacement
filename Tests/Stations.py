import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('check', Path(__file__).resolve().parents[1] / 'check.py')
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


@patch('builtins.print', new=lambda *args, **kwargs: None)
class Stations(unittest.TestCase):
    playlist = b'#EXTM3U\n#EXTINF:6,\naudio.aac\n\n#EXT-X-ENDLIST'

    def test_partial_failure(self):
        def fetch(url):
            if 'missing' in url:
                raise OSError('simulated outage')
            if url.endswith('.m3u8'):
                return self.playlist
            if url.endswith('/audio.aac'):
                return b'audio'
            self.assertIn('broadcasts?service=working', url)
            return b'{"data":[{"on_air":false}]}'

        with patch.object(Path, 'read_text', return_value='missing 1\n\nworking 2'), \
                patch.object(check, 'fetch', side_effect=fetch) as requests:
            self.assertEqual(check.main(), 1)
            self.assertEqual(requests.call_count, 4)
            self.assertTrue(check.check('working 2'))

    def test_missing_media_or_schedule(self):
        for responses in ([b'#EXTM3U'], [self.playlist, b''], [self.playlist, self.playlist],
                          [self.playlist, b'audio', b'{"data":[]}']):
            with patch.object(check, 'fetch', side_effect=responses):
                self.assertFalse(check.check('broken 1'))


if __name__ == '__main__':
    unittest.main()
