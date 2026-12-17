from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from http.client import HTTPException
import json
from pathlib import Path
import sys
from urllib.parse import urljoin
from urllib.request import urlopen
from zoneinfo import ZoneInfo


def fetch(url):
    with urlopen(url, timeout=15) as response:
        return response.read()


def check(line):
    station, *fields = line.split()
    try:
        pool, *_ = fields
        url = (f'https://as-hls-ww-live.akamaized.net/pool_{pool}/live/ww/'
               f'{station}/{station}.isml/{station}-audio=320000.m3u8')
        playlist = fetch(url).decode().splitlines()
        segments = [row.strip() for row in playlist if row.strip() and not row.lstrip().startswith('#')]
        if not segments or not any(row.startswith('#EXTINF:') for row in playlist):
            raise ValueError('no media segments')
        audio = fetch(urljoin(url, segments[-min(10, len(segments))]))
        if not audio or audio.lstrip().startswith((b'#EXTM3U', b'<')):
            raise ValueError('invalid media response')
        today = datetime.now(ZoneInfo('Europe/London')).date()
        guide = fetch(f'https://rms.api.bbc.co.uk/v2/broadcasts?service={station}&date={today}&limit=100')
        shows = json.loads(guide)['data']
        if not isinstance(shows, list) or not shows:
            raise ValueError('empty schedule')
        current = [show['programme']['titles']['primary'] for show in shows if show.get('on_air')]
        print(station, len(segments), 'segments,', len(audio), 'bytes,', len(shows), 'shows', current)
        return True
    except (HTTPException, OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(station, error, file=sys.stderr)
        return False


def main():
    lines = Path(__file__).with_name('Stations.txt').read_text().splitlines()
    with ThreadPoolExecutor(4) as pool:
        results = list(pool.map(check, (line for line in lines if line.strip())))
    print(f'{sum(results)}/{len(results)} stations passed')
    return 0 if results and all(results) else 1


if __name__ == '__main__':
    sys.exit(main())
