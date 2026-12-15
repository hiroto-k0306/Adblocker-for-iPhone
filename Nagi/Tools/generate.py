#!/usr/bin/env python3
"""Compile the offline Safari base. The Swift compiler adds the three optional lists."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "Rules" / "core.json"
LABEL = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
HOST = re.compile(r"(?=.{1,253}\Z)(?:" + LABEL + r"\.)+[a-z](?:[a-z0-9-]{0,60}[a-z0-9])\Z")
SUBRESOURCES = ["image","style-sheet","script","font","raw","svg-document","media","ping"]
# No global types, lists, pseudo-classes, universal selectors or CSS declarations.
TAG = r"(?:(?:div|ins|iframe|aside))?"
QUALIFIER = r'(?:[.#][a-zA-Z_][\w-]*|\[[a-zA-Z_][\w-]*(?:[\^$*]?="[^"\\\[\]{}()<>@;\r\n]{1,140}"(?: i)?)?\])'
SELECTOR = re.compile(TAG + QUALIFIER + r"{1,6}\Z",re.ASCII)

def lines(filename):
    result = set()
    for line in (ROOT / "Rules" / filename).read_text(encoding="utf-8").splitlines():
        item = line.strip()
        if not item or item.startswith("# "):
            continue
        if item in result:
            raise ValueError(f"{filename}: duplicate {item!r}")
        result.add(item)
    return sorted(result)

def domains(filename):
    names = lines(filename)
    for name in names:
        if not HOST.fullmatch(name):
            raise ValueError(f"{filename}: invalid domain {name!r}")
        if any(name.endswith("." + parent) for parent in names):
            raise ValueError(f"{filename}: redundant subdomain {name!r}")
    return names

def safe_selector(item):
    return bool(len(item) <= 220 and SELECTOR.fullmatch(item) and
                re.search("advert|ads?|gpt|taboola|outbrain|trc_rbox|google-auto|googlesyndication",item,re.I)
                and not re.search(r'iframe\[src\*=',item,re.I))

def safe_site_selector(host,item):
    if host=="youtube.com":
        return bool(re.fullmatch(r"yt[dm]-(?:ad-slot|display-ad|in-feed-ad-layout|promoted-video)-renderer",item))
    if host=="twitch.tv":
        return bool(item==".stream-display-ad__wrapper" or
                    re.fullmatch(r'\[data-test-selector="(?:shoppable-)?sda-(?:wrapper|container|frame)"\]',item) or
                    re.fullmatch(r'\[data-a-target="(?:shoppable-ad-surface|(?:directory|following)-banner-ad-slot)"\]',item))
    return False

def rules():
    output = []
    def pair(trigger,types=SUBRESOURCES):
        output.append({"trigger": {**trigger, "resource-type": types}, "action": {"type":"block"}})
        output.append({"trigger": {**trigger, "resource-type": ["document"], "load-context": ["child-frame"]}, "action": {"type":"block"}})
    def host_pattern(name,subdomains):
        return r"^https?://" + (r"([a-z0-9_-]+\.)*" if subdomains else "") + name.replace(".",r"\.") + r"\.?"
    base = domains("domains.txt")
    for name in base:
        pair({"url-filter":host_pattern(name,True)+"[:/]", "url-filter-is-case-sensitive":True, "load-type":["third-party"]})
    for item in lines("site-pairs.txt"):
        top, target = item.split()
        if not HOST.fullmatch(top) or target not in base or not target.endswith("."+top):
            raise ValueError("site-pairs.txt: invalid pair "+item)
        pair({"url-filter":host_pattern(target,False)+"[:/]", "url-filter-is-case-sensitive":True,
              "if-domain":["*"+top,"*"+top+"."],"load-type":["first-party"]},["image","script","raw","media","ping"])
    # Match only these endpoints, never /adsettings or /ads-preview.
    for endpoint in ["ads","2018-01-01/ads","2018-01-01/3p/ads"]:
        prefix=host_pattern("edge.ads.twitch.tv",False)+r"(:[0-9]+)?/"+endpoint
        for end in ["$", "[/?#]"]:
            pair({"url-filter":prefix+end, "url-filter-is-case-sensitive":True, "if-domain":["*twitch.tv","*twitch.tv."]},
                 ["raw","image","script","media"])
    for selector in lines("selectors.txt"):
        if not safe_selector(selector):
            raise ValueError("selectors.txt: unsupported or broad selector "+selector)
        output.append({"trigger":{"url-filter":".*"},"action":{"type":"css-display-none","selector":selector}})
    for item in lines("site-selectors.txt"):
        host,selector=item.split()
        if not safe_site_selector(host,selector):
            raise ValueError("site-selectors.txt: unsupported selector "+item)
        output.append({"trigger":{"url-filter":".*","if-domain":["*"+host,"*"+host+"."]},
                       "action":{"type":"css-display-none","selector":selector}})
    return output

def build():
    return json.dumps(rules(),ensure_ascii=False,separators=(",",":"))+"\n"

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--check",action="store_true")
    args=parser.parse_args()
    data=build().encode()
    domains("allow-sites.txt")
    if args.check:
        if OUTPUT.read_bytes()!=data:
            raise SystemExit("Drift in Rules/core.json. Run Tools/build.sh")
    else:
        OUTPUT.write_bytes(data)
    print(f"{len(domains('domains.txt'))} domains, {len(lines('site-pairs.txt'))} same-site pairs, {len(lines('selectors.txt'))+len(lines('site-selectors.txt'))} cosmetic selectors, {len(rules())} base rules")
