import concurrent.futures, urllib.request, datetime, json
def fetch(url):
    return urllib.request.urlopen(url, timeout=15).read()
def check(line):
    s,p,*_ = line.split()
    try:
        url=f'https://as-hls-ww-live.akamaized.net/pool_{p}/live/ww/{s}/{s}.isml/{s}-audio=320000.m3u8'
        playlist=fetch(url).decode().splitlines()
        audio=fetch(urllib.parse.urljoin(url,playlist[-20]))
        data=json.loads(fetch(f'https://rms.api.bbc.co.uk/v2/broadcasts?service={s}&date={datetime.date.today()}&limit=100'))['data']
        print(s,len(playlist),len(audio),len(data),[b['programme']['titles']['primary'] for b in data if b['on_air']])
    except Exception as e: print(s,e)
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    list(pool.map(check,open('Stations.txt')))
