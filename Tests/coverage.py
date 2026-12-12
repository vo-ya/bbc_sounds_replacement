"""Check BBC on-demand audio. Only report success after decoding a short sample."""
import concurrent.futures
import json
import subprocess

ROOT = "https://rms.api.bbc.co.uk/v2/"

def get(url):
    return json.loads(subprocess.check_output(["curl", "--max-time", "12", "--retry", "1", "-sSL", url]))

def check(network):
    name = network["short_title"]
    key = network["id"]
    try:
        page = get(ROOT + "programmes/playable?network=" + key + "&limit=10")
        candidates = [item for item in page["data"] if item["network"]["id"] == key]
        if not candidates:
            return name, key, "no listings", page["total"]
        errors = []
        for item in candidates:
            try:
                media = get("https://open.live.bbc.co.uk/mediaselector/6/select/version/2.0/mediaset/pc/vpid/" + item["id"] + "/format/json")
                urls = [link["href"] for m in media.get("media",[]) if m.get("kind") == "audio"
                        for link in m.get("connection",[]) if link.get("transferFormat") == "hls" and link["href"].startswith("https:")]
                if not urls:
                    errors.append(media.get("result", "no HLS"))
                    continue
                audio = subprocess.run(["ffmpeg","-nostdin","-v","error","-i",urls[0],"-t","1","-map","0:a:0","-f","s16le","-"],
                                       capture_output=True, timeout=18)
                if audio.returncode == 0 and len(audio.stdout) > 10000:
                    return name, key, "decoded", item["id"]
                errors.append("audio failed")
            except Exception as exc:
                errors.append(type(exc).__name__)
        return name, key, "failed", errors
    except Exception as exc:
        return name, key, "unknown", type(exc).__name__

if __name__ == "__main__":
    networks = get(ROOT + "networks?limit=100")["data"]
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        for result in pool.map(check,networks):
            print(*result, sep=" | ", flush=True)
