#!/usr/bin/env python3
"""Offline checks: production content rules, inclusion boundaries, and build layout."""
from pathlib import Path
import hashlib, json, plistlib, re, struct, sys, unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"Tools"))
import generate, project

RULES=json.loads(generate.OUTPUT.read_bytes())
NET=[rule["trigger"] for rule in RULES if rule["action"]["type"]=="block"]
CSS=[rule["action"]["selector"] for rule in RULES if rule["action"]["type"]=="css-display-none"]
NAMES=generate.domains("domains.txt")

def should_block(url,resource="script",party="third-party",context="child-frame",top="news.example.net"):
    # Structural oracle for the subset of WebKit's rule language generated here.
    for t in NET:
        if "if-domain" in t and not any(top==d[1:] or top.endswith("."+d[1:]) for d in t["if-domain"]):
            continue
        if (resource in t["resource-type"] and party in t.get("load-type",[party]) and
            context in t.get("load-context",[context]) and re.match(t["url-filter"],url)):
            return True
    return False

class Rules(unittest.TestCase):
    def test_current(self):
        self.assertEqual(generate.OUTPUT.read_bytes(), generate.build().encode())
        self.assertEqual(len(NET),2*len(NAMES)+2*len(generate.lines("site-pairs.txt"))+12)
        self.assertEqual(CSS,generate.lines("selectors.txt")+[x.split()[1] for x in generate.lines("site-selectors.txt")])
        self.assertEqual(len(RULES),len(CSS)+len(NET))
        self.assertGreater(len(NAMES),0)
        self.assertGreater(len(CSS),0)

    def test_host_boundaries(self):
        for domain in NAMES:
            # Each pair of emitted rules should match exactly one hostname tree.
            pair=NET[NAMES.index(domain)*2:NAMES.index(domain)*2+2]
            first,frame=pair
            self.assertEqual(first["url-filter"],frame["url-filter"])
            self.assertEqual(first["load-type"],["third-party"])
            self.assertEqual(frame["load-type"],["third-party"])
            self.assertNotIn("document",first["resource-type"])
            self.assertEqual(frame["load-context"],["child-frame"])
            self.assertEqual(frame["resource-type"],["document"])
            pattern=re.compile(first["url-filter"])
            for url in [f"https://{domain}/x",f"http://a.b.{domain}:8080/ad",f"https://0-x.{domain}/",f"https://{domain}./",f"https://{domain}.:8080/x"]:
                self.assertIsNotNone(pattern.match(url),url)
            for url in [f"https://not{domain}/",f"https://{domain}.example.org/",
                        f"https://news.example/?ref=https://{domain}/",f"https://{domain}@example.org/"]:
                self.assertIsNone(pattern.match(url),url)

    def test_load_context(self):
        url="https://googleads.g.doubleclick.net/creative"
        for resource in ["script","image","media","raw","style-sheet","font","document"]:
            self.assertTrue(should_block(url,resource))
            self.assertFalse(should_block(url,resource,party="first-party"))
        self.assertFalse(should_block(url,"document",context="top-frame"))
        self.assertTrue(should_block(url,"image",context="top-frame"))
        for safe in ["https://www.google.com/","https://www.google.co.jp/search","https://www.youtube.com/watch",
                     "https://www.amazon.co.jp/","https://www.yahoo.co.jp/","https://news.yahoo.co.jp/",
                     "https://i.ytimg.com/","https://cdn.example.org/x/ads/","https://accounts.google.com/"]:
            self.assertFalse(should_block(safe),safe)

    def test_selectors(self):
        fixture=(ROOT/"Tests/fixture.html").read_text(encoding="utf-8")
        self.assertIn('class="advertisement"',fixture)
        self.assertIn("div.advertisement",CSS)
        self.assertIn("default-src 'none'",fixture)
        for selector in CSS:
            self.assertNotIn(selector,["*", "html","body", "main","p","div","article","#keep","#article","iframe",".banner"])
        self.assertNotRegex(fixture,r'(?i)<script|<link|\ssrc=')

    def test_scoped_network(self):
        for line in generate.lines("site-pairs.txt"):
            host,ad=line.split()
            url="https://"+ad+"/r.js"
            self.assertTrue(should_block(url,party="first-party",top="news."+host))
            self.assertFalse(should_block(url,party="first-party",top="not"+host))
            self.assertFalse(should_block(url,resource="document",party="first-party",context="top-frame",top=host))
        root="https://edge.ads.twitch.tv"
        for path in ["/ads","/ads?x=1","/ads/asset","/2018-01-01/ads","/2018-01-01/3p/ads"]:
            self.assertTrue(should_block(root+path,resource="raw",party="first-party",top="www.twitch.tv"))
            self.assertFalse(should_block(root+path,resource="raw",top="nottwitch.tv"))
        for path in ["/","/ads-cost","/adsettings","/2018-01-01/ads2"]:
            self.assertFalse(should_block(root+path,top="www.twitch.tv"))
        for url in ["https://usher.ttvnw.net/stream.m3u8","https://gql.twitch.tv/gql","https://static.twitchcdn.net/player.js"]:
            self.assertFalse(should_block(url,top="www.twitch.tv"))

    def test_unsafe_selector(self):
        for s in ["html, body","div[","div","div.ad,body","*","body.ad","iframe[src*=\"yads.c.yimg.jp/\"]",".ad{display:none}","[style*=bad]"]:
            self.assertFalse(generate.safe_selector(s),s)

        for host, css in [("youtube.com","video"),("twitch.tv",".video-player"),("twitch.tv","button"),("twitch.tv","[data-a-target=\"video-player\"]"),("google.com","ytm-ad-slot-renderer")]:
            self.assertFalse(generate.safe_site_selector(host,css))
    def test_integrity(self):
        data=(ROOT/"Extension/blockerList.json").read_bytes()
        info=json.loads((ROOT/"Rules/bundled.json").read_bytes())
        generated=json.loads(data)
        self.assertEqual(hashlib.sha256(data).hexdigest(),info["rulesHash"])
        self.assertLess(len(data),12000000)
        self.assertEqual(len(generated),len({json.dumps(row,sort_keys=True) for row in generated}))
        self.assertGreater(info["network"],len(NET))
        self.assertGreater(info["cosmetic"],len(CSS))
        for field,action in [("network","block"),("cosmetic","css-display-none"),("exceptions","ignore-previous-rules")]:
            self.assertEqual(info[field],sum(r["action"]["type"]==action for r in generated))
        for r in generated:
            t,a=r["trigger"],r["action"]
            self.assertIn(a["type"],{"block","css-display-none","ignore-previous-rules"})
            if a["type"]=="block":
                self.assertTrue(t["url-filter"].startswith("^https?://"))
                if "document" in t["resource-type"]:
                    self.assertEqual(t["load-context"],["child-frame"])
            for key in ("if-domain", "unless-domain"):
                if key in t:
                    self.assertTrue(all(h.startswith("*") and generate.HOST.fullmatch(h[1:].removesuffix(".")) for h in t[key]))
        self.assertFalse(info["options"]["youtubeSkip"] or info["options"]["twitchSkip"])
        domains=generate.domains("allow-sites.txt")
        self.assertEqual(info["options"]["sites"],domains)
        if domains:
            self.assertEqual(generated[-1],{"trigger":{"url-filter":".*","if-domain":[h for d in domains for h in ("*"+d,"*"+d+".")]},"action":{"type":"ignore-previous-rules"}})
        self.assertEqual(generated[-len(RULES)-bool(domains):-1 if domains else None],RULES)
        exc=next(i for i,r in enumerate(generated) if r["action"]["type"]=="ignore-previous-rules")
        self.assertTrue(all(r["action"]["type"]=="css-display-none" and "if-domain" not in r["trigger"] for r in generated[:exc]))
        self.assertIn("*twitch.tv",generated[exc]["trigger"]["if-domain"])
        self.assertIn("*youtube.com",generated[exc]["trigger"]["if-domain"])
        self.assertTrue(any(r["action"]["type"]=="css-display-none" and "if-domain" in r["trigger"] for r in generated[exc+1:]))
        self.assertEqual(info["selectors"],sum(len(r["action"]["selector"].split(",")) for r in generated if r["action"]["type"]=="css-display-none"))

    def test_filter_sources(self):
        info=json.loads((ROOT/"Rules/bundled.json").read_bytes())
        notice=(ROOT/"Filters/NOTICE.txt").read_text(encoding="utf-8")
        self.assertEqual(set(info["sources"]),{"easylist","easyprivacy","japanese"})
        for key,stamp in info["sources"].items():
            raw=(ROOT/("Filters/"+key+".txt")).read_bytes()
            self.assertEqual(stamp["digest"],hashlib.sha256(raw).hexdigest())
            self.assertIn(stamp["digest"],notice)
            self.assertIn("! Version: "+stamp["version"],raw[:2048].decode("utf-8",errors="ignore"))
            self.assertIn("v"+stamp["version"],notice)

    def test_reject_non_hosts(self):
        for bad in ["host","EXAMPLE.com","https://example.com","a..b","example.org/a","*.example.org","!","-example.org","a.org-","ads-.co.jp","example.c","example.99","a"*64+".org"]:
            with patch.object(generate,"lines",return_value=[bad]):
                with self.assertRaises(ValueError):generate.domains("test")
        with patch.object(generate,"lines",return_value=["ad.example.org","example.org"]):
            with self.assertRaises(ValueError):generate.domains("test")

class BuildLayout(unittest.TestCase):
    def test_project(self):
        # The optional --check mode is for a pristine source distribution only.
        # Xcode can reorder entries and insert DEVELOPMENT_TEAM after signing.
        data=project.project()
        objects=data["objects"]
        app,ext,video=objects[data["rootObject"]]["targets"]
        checked=(project.PROJECT/"project.pbxproj").read_text(encoding="utf-8")
        for key in re.findall(r'\b[A-F0-9]{24}\b',project.serialize(data)):
            self.assertIn(key,objects)
        self.assertEqual({objects[d]["target"] for d in objects[app]["dependencies"]},{ext,video})
        for key,suffix in [(app,""),(ext,".Blocker"),(video,".Video")]:
            t=objects[key]
            self.assertIn(key,checked)
            phases={objects[p]["isa"]:objects[p] for p in t["buildPhases"]}
            def files(kind):
                return {objects[objects[p]["fileRef"]]["path"] for p in phases["PBX"+kind+"BuildPhase"]["files"]}
            for name in files("Sources") | files("Resources"):
                self.assertIn(name,checked)
                self.assertTrue((ROOT/name).exists())
            self.assertIn("Shared/Storage.swift",files("Sources"))
            self.assertIn("Rules/bundled.json",files("Resources"))
            self.assertIn("PrivacyInfo.xcprivacy",files("Resources"))
            self.assertEqual(len(files("Resources")),len({Path(p).name for p in files("Resources")}))
            if key!=video:self.assertIn("Extension/blockerList.json",files("Resources"))
            if key==video:self.assertIn("Video/manifest.json",files("Resources"))
            if key==app:
                self.assertIn("Tests/fixture.html",files("Resources"))
                self.assertIn("App/NagiApp.swift",files("Sources"))
                self.assertEqual(files("CopyFiles"),{"NagiBlocker.appex","NagiVideo.appex"})
                self.assertEqual(phases["PBXCopyFilesBuildPhase"]["dstSubfolderSpec"],13)
            configs=objects[t["buildConfigurationList"]]["buildConfigurations"]
            self.assertEqual(len(configs),4)
            for conf in configs:
                local=objects[conf]["name"].startswith("Local")
                s=objects[conf]["buildSettings"]
                self.assertEqual(s["PRODUCT_BUNDLE_IDENTIFIER"],"$(NAGI_BASE_ID)"+(".local" if local else "")+suffix)
                self.assertEqual(s.get("CODE_SIGN_ENTITLEMENTS"),None if local else "Nagi.entitlements")
        for prefix in ["","Local"]:
            filename="Nagi"+(" Local" if prefix else "")+".xcscheme"
            scheme=ET.parse(project.PROJECT/"xcshareddata/xcschemes"/filename)
            self.assertEqual(scheme.find(".//LaunchAction//BuildableReference").get("BlueprintIdentifier"),app)
            self.assertEqual(scheme.find(".//LaunchAction").get("buildConfiguration"),prefix+"Debug")
            self.assertEqual(scheme.find(".//ArchiveAction").get("buildConfiguration"),prefix+"Release")

    def test_permissions(self):
        def read(path):return plistlib.loads((ROOT/path).read_bytes())
        self.assertEqual(read("Nagi.entitlements"),{"com.apple.security.application-groups":["$(NAGI_GROUP_ID)"]})
        info=read("App/Info.plist")
        self.assertEqual(info["UIBackgroundModes"],["fetch"])
        self.assertEqual(info["BGTaskSchedulerPermittedIdentifiers"],["$(PRODUCT_BUNDLE_IDENTIFIER).refresh"])
        self.assertNotIn("UIBackgroundModes",read("App/Local-Info.plist"))
        for folder in ["App","Video","Extension"]:
            self.assertEqual(read(folder+"/Info.plist")["NagiGroupID"],"$(NAGI_GROUP_ID)")
        self.assertEqual(read("Video/Info.plist")["NSExtension"]["NSExtensionPointIdentifier"],"com.apple.Safari.web-extension")
        manifest=json.loads((ROOT/"Video/manifest.json").read_bytes())
        self.assertEqual(manifest["permissions"],["nativeMessaging"])
        self.assertFalse(manifest["background"]["persistent"])
        self.assertNotIn("host_permissions",manifest)
        [script]=manifest["content_scripts"]
        self.assertEqual(set(script["matches"]),{"https://"+s+h+"/*" for s in ["","m.","www."] for h in ["twitch.tv","youtube.com"]})
        self.assertFalse(script["all_frames"])
        for file in (ROOT/"Video").glob("*.js"):
            self.assertNotRegex(file.read_text(encoding="utf-8"),r"eval\(|XMLHttpRequest|fetch\(|localStorage|currentTime\s*=|\.muted\s*=|\.playbackRate\s*=")

    def test_plist(self):
        ext=plistlib.loads((ROOT/"Extension/Info.plist").read_bytes())["NSExtension"]
        self.assertEqual(ext["NSExtensionPointIdentifier"],"com.apple.Safari.content-blocker")
        name=ext["NSExtensionPrincipalClass"].split(".")[-1]
        self.assertIn(f"class {name}: NSObject, NSExtensionRequestHandling",(ROOT/"Extension/ActionRequestHandler.swift").read_text())
        self.assertIn(' + ".Blocker"',(ROOT/"App/Protection.swift").read_text())
        privacy=plistlib.loads((ROOT/"PrivacyInfo.xcprivacy").read_bytes())
        self.assertFalse(privacy["NSPrivacyTracking"])
        self.assertFalse(privacy["NSPrivacyCollectedDataTypes"])

    def test_icon(self):
        p=ROOT/"App/Assets.xcassets/AppIcon.appiconset"
        config=json.loads((p/"Contents.json").read_bytes())["images"][0]
        data=(p/config["filename"]).read_bytes()
        self.assertEqual(data[:8],b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">IIBB",data[16:26]),(1024,1024,8,2))

    def test_no_remote_api_in_app_ui_or_extensions(self):
        for folder in ["App","Extension","Video"]:
            for swift in (ROOT/folder).glob("*.swift"):
                self.assertNotRegex(swift.read_text(encoding="utf-8"),r'URLSession|https?://|NetworkExtension|NEVPN|NSLog\(')
        self.assertIn("NSItemProvider(contentsOf: url)",(ROOT/"Extension/ActionRequestHandler.swift").read_text())

if __name__=="__main__":
    unittest.main(verbosity=2)
