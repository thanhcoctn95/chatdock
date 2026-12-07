#!/usr/bin/env python3
"""Downloads each service's own app icon (apple-touch-icon / web manifest / favicon) into
Resources/ServiceIcons/<id>.png. Run by hand when adding a service; the PNGs are committed.

Usage: scripts/fetch-icons.py [id ...]
"""
import html.parser
import json
import os
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Resources", "ServiceIcons")
UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

# id -> page whose icon is used (often the product's marketing page has the cleanest icon),
# optionally followed by a direct icon URL that wins when given.
PAGES = {
    "zalo": ["https://chat.zalo.me/"],
    "messenger": ["https://www.messenger.com/"],
    "instagram": ["https://www.instagram.com/"],
    "discord": ["https://discord.com/"],
    "whatsapp": ["https://web.whatsapp.com/"],
    "telegram": ["https://web.telegram.org/a/"],
    "shopee-seller": ["https://banhang.shopee.vn/"],
    "tiktok-shop": ["https://seller-vn.tiktok.com/"],
    "meta-business": ["https://business.facebook.com/"],
    "zalo-oa": ["https://oa.zalo.me/"],
    "lazada-seller": ["https://sellercenter.lazada.vn/"],
    "pancake": ["https://pancake.vn/"],
    "gmail": ["https://mail.google.com/", "https://ssl.gstatic.com/ui/v1/icons/mail/rfr/gmail.ico"],
    "slack": ["https://slack.com/"],
    "teams": ["https://teams.microsoft.com/"],
    "lark": ["https://www.larksuite.com/"],
    "outlook": ["https://outlook.live.com/"],
    "google-calendar": ["https://calendar.google.com/"],
    "facebook": ["https://www.facebook.com/"],
    "linkedin": ["https://www.linkedin.com/"],
    "threads": ["https://www.threads.com/"],
    "x": ["https://x.com/"],
    "youtube": ["https://www.youtube.com/"],
    "tiktok": ["https://www.tiktok.com/"],
}


class IconParser(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.icons = []
        self.manifest = None

    def handle_starttag(self, tag, attrs):
        if tag != "link":
            return
        a = dict(attrs)
        rel = (a.get("rel") or "").lower()
        href = a.get("href")
        if not href:
            return
        if "manifest" in rel:
            self.manifest = href
        elif "icon" in rel:
            size = 0
            for part in (a.get("sizes") or "").split():
                try:
                    size = max(size, int(part.lower().split("x")[0]))
                except ValueError:
                    pass
            if "apple-touch-icon" in rel:
                size = max(size, 180)
            if (a.get("type") or "").endswith("svg") or href.split("?")[0].endswith(".svg"):
                size = max(size, 1)
            self.icons.append((size, href))


def get(url):
    request = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "vi,en;q=0.8"})
    with urllib.request.urlopen(request, timeout=20) as response:
        return response.geturl(), response.read()


def candidates(page):
    final, body = get(page)
    parser = IconParser()
    parser.feed(body.decode("utf-8", "replace"))
    found = [(size, urllib.parse.urljoin(final, href)) for size, href in parser.icons]
    if parser.manifest:
        try:
            murl = urllib.parse.urljoin(final, parser.manifest)
            _, mbody = get(murl)
            for icon in json.loads(mbody).get("icons", []):
                size = max([int(s.split("x")[0]) for s in icon.get("sizes", "0x0").split() if "x" in s] or [0])
                found.append((size, urllib.parse.urljoin(murl, icon["src"])))
        except Exception as error:  # noqa: BLE001
            print(f"  manifest failed: {error}")
    origin = "{0.scheme}://{0.netloc}".format(urllib.parse.urlparse(final))
    found += [(180, origin + "/apple-touch-icon.png"), (16, origin + "/favicon.ico")]
    return sorted(found, key=lambda item: -item[0])


def to_png(data, dest):
    """Converts whatever arrived (png/ico/svg/webp) to a 256px PNG with sips/qlmanage."""
    with tempfile.TemporaryDirectory() as tmp:
        raw = os.path.join(tmp, "icon")
        if data.lstrip()[:5] in (b"<?xml", b"<svg ") or b"<svg" in data[:300]:
            raw += ".svg"
            with open(raw, "wb") as f:
                f.write(data)
            subprocess.run(["qlmanage", "-t", "-s", "256", "-o", tmp, raw], capture_output=True)
            raw = raw + ".png"
        else:
            with open(raw, "wb") as f:
                f.write(data)
        source = subprocess.run(["sips", "-g", "pixelWidth", raw], capture_output=True, text=True).stdout.split()
        width = int(source[-1]) if source and source[-1].isdigit() else 0
        if width < 120:
            return width
        result = subprocess.run(
            ["sips", "-s", "format", "png", "-Z", "256", raw, "--out", dest], capture_output=True
        )
        if result.returncode != 0 or not os.path.exists(dest):
            raise RuntimeError(result.stderr.decode() or "sips failed")
    return width


def main(ids):
    os.makedirs(OUT, exist_ok=True)
    for service in ids:
        page, *direct = PAGES[service]
        dest = os.path.join(OUT, service + ".png")
        try:
            options = [(999, url) for url in direct] + candidates(page)
        except Exception as error:  # noqa: BLE001
            print(f"{service}: page failed: {error}")
            options = [(999, url) for url in direct]
        host = urllib.parse.urlparse(page).netloc
        options.append((0, "https://t3.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON&fallback_opts=TYPE,SIZE,URL&size=256&url=https://" + host))
        for size, url in options:
            try:
                _, data = get(url)
                width = to_png(data, dest)
                if width < 120:
                    print(f"{service}: {url} too small ({width}px), trying next")
                    continue
                print(f"{service}: {url} ({width}px)")
                break
            except Exception as error:  # noqa: BLE001
                continue
        else:
            print(f"{service}: NO ICON")


if __name__ == "__main__":
    main(sys.argv[1:] or list(PAGES))
