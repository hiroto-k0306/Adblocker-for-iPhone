"""凪: inspect and verify unsigned, opt-in split DNS profiles. Python 3.9+, no network."""
import argparse
import hashlib
import ipaddress
import plistlib
import re
import unittest
import uuid
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
PROFILE = HERE / "Nagi-LimitedDNS.mobileconfig"
REWARD_SAFE_PROFILE = HERE / "Nagi-LimitedDNS-RewardSafe.mobileconfig"
CHECKSUM = HERE / "SHA256SUMS"
NAME = "凪 | 広告ドメイン限定DNS"
REWARD_SAFE_NAME = "凪 | 広告ドメイン限定DNS（リワード温存版）"
IDENTIFIER = "local.nagi.optional.limiteddns"
REWARD_SAFE_IDENTIFIER = "local.nagi.optional.limiteddns.rewardsafe"
RESOLVER = "https://dns.adguard-dns.com/dns-query"
ADDRESSES = ("94.140.14.14", "94.140.15.15", "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff")

# An explicit set of candidate ad domains, not a local or exhaustive blocklist.
# Each entry and its subdomains are routed to the resolver, which decides the answer.
SCOPE = (
    "ad-generation.jp",
    "ad-stir.com",
    "adcolony.com",
    "admob.com",
    "ads.inmobi.com",
    "adservice.google.com",
    "adsrvr.org",
    "amazon-adsystem.com",
    "applovin.com",
    "chartboost.com",
    "criteo.com",
    "criteo.net",
    "doubleclick.net",
    "edge.ads.twitch.tv",
    "i-mobile.co.jp",
    "iads.unity3d.com",
    "maio.jp",
    "mediation.unity3d.com",
    "nend.net",
    "pagead2.googlesyndication.com",
    "supersonicads.com",
    "unityads.unity3d.com",
    "vungle.com",
    "yads.yahoo.co.jp",
)

# Excludes game rewarded-video SDKs and Google AdMob/DoubleClick so rewarded video ads keep working.
REWARD_SAFE_SCOPE = (
    "ad-generation.jp",
    "ad-stir.com",
    "adsrvr.org",
    "amazon-adsystem.com",
    "criteo.com",
    "criteo.net",
    "edge.ads.twitch.tv",
    "i-mobile.co.jp",
    "nend.net",
    "yads.yahoo.co.jp",
)


@dataclass(frozen=True)
class ProfileSpec:
    path: Path
    name: str
    identifier: str
    root_uuid: str
    child_uuid: str
    scope: tuple
    description: str


STANDARD_SPEC = ProfileSpec(
    path=PROFILE,
    name=NAME,
    identifier=IDENTIFIER,
    root_uuid="0816D72E-0355-4A7E-99B0-EED40396675C",
    child_uuid="DFED11E7-359C-4B40-BA8E-BDDDCC621D7A",
    scope=SCOPE,
    description=(
        f"個人用・試験版。指定の{len(SCOPE)}ドメインとそのサブドメインのDNS問い合わせ先を外部のAdGuard DNSに変更します。"
        "アプリの機能や動画広告の報酬に影響する場合があります。元に戻すには、このプロファイルを削除してください。"
    ),
)

REWARD_SAFE_SPEC = ProfileSpec(
    path=REWARD_SAFE_PROFILE,
    name=REWARD_SAFE_NAME,
    identifier=REWARD_SAFE_IDENTIFIER,
    root_uuid="7E8B6E4A-2A1D-4E53-9C4B-1D8A9E52B310",
    child_uuid="4C91A2F0-8B3E-4D67-A12C-6F3E7B904A85",
    scope=REWARD_SAFE_SCOPE,
    description=(
        f"個人用・試験版。リワード動画広告とGoogle AdMob系を除いた指定{len(REWARD_SAFE_SCOPE)}ドメインとそのサブドメインの"
        "DNS問い合わせ先を外部のAdGuard DNSに変更します。元に戻すには、このプロファイルを削除してください。"
    ),
)

SPECS = (STANDARD_SPEC, REWARD_SAFE_SPEC)


def build(spec: ProfileSpec = STANDARD_SPEC):
    """Pure function; no changes to the OS or network."""
    common = {"PayloadVersion": 1, "PayloadDisplayName": spec.name}
    settings = {
        "DNSProtocol": "HTTPS",
        "ServerURL": RESOLVER,
        "ServerAddresses": list(ADDRESSES),
        "SupplementalMatchDomains": list(spec.scope),
    }
    child = {
        **common,
        "PayloadType": "com.apple.dnsSettings.managed",
        "PayloadIdentifier": spec.identifier + ".dns",
        "PayloadUUID": spec.child_uuid,
        "PayloadDescription": "対象ドメインの問い合わせ先：dns.adguard-dns.com（DNS over HTTPS）。広告の判定はAdGuard DNSが行います。",
        "DNSSettings": settings,
    }
    return {
        **common,
        "PayloadType": "Configuration",
        "PayloadIdentifier": spec.identifier,
        "PayloadUUID": spec.root_uuid,
        "PayloadDescription": spec.description,
        "PayloadRemovalDisallowed": False,
        "PayloadContent": [child],
    }


def encoded(spec: ProfileSpec = STANDARD_SPEC):
    return plistlib.dumps(build(spec), fmt=plistlib.FMT_XML, sort_keys=False)


def digest_lines():
    return "".join(
        hashlib.sha256(spec.path.read_bytes()).hexdigest() + "  " + spec.path.name + "\n"
        for spec in SPECS
    )


def verify(data, spec: ProfileSpec = STANDARD_SPEC):
    # Strict byte comparison rejects e.g. duplicate dictionary keys, hidden
    # payloads and additional resolver endpoints before parsing any external XML.
    if data != encoded(spec):
        raise ValueError("配布用の定義と一致しません。インストールしないでください。")
    return plistlib.loads(data)


def in_scope(host, scope=SCOPE):
    """Model Apple's documented suffix matching, not an iOS network test."""
    host = host.lower().rstrip(".")
    return any(host == part or host.endswith("." + part) for part in scope)


class ProfileTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.loaded = []
        for spec in SPECS:
            raw = spec.path.read_bytes()
            root = verify(raw, spec)
            child, = root["PayloadContent"]
            cls.loaded.append((spec, raw, root, child, child["DNSSettings"]))

    def test_hash_and_readable_format(self):
        self.assertEqual(CHECKSUM.read_text(encoding="utf-8"), digest_lines())
        for _, raw, _, _, _ in self.loaded:
            self.assertTrue(raw.startswith(b'<?xml version="1.0"'))
        self.assertEqual({p.name for p in HERE.glob("*.mobileconfig")}, {s.path.name for s in SPECS})

    def test_dns_only_and_removable(self):
        shared = {"PayloadType", "PayloadVersion", "PayloadUUID", "PayloadIdentifier",
                  "PayloadDescription", "PayloadDisplayName"}
        for _, _, root, child, dns in self.loaded:
            self.assertEqual(set(root), shared | {"PayloadRemovalDisallowed", "PayloadContent"})
            self.assertEqual(root["PayloadType"], "Configuration")
            self.assertIs(root["PayloadRemovalDisallowed"], False)
            self.assertEqual(set(child), shared | {"DNSSettings"})
            self.assertEqual(child["PayloadType"], "com.apple.dnsSettings.managed")
            self.assertEqual(set(dns), {"DNSProtocol", "ServerURL", "ServerAddresses",
                                        "SupplementalMatchDomains"})

    def test_identity(self):
        uuids = set()
        ids = set()
        for spec, _, root, child, _ in self.loaded:
            for item in (root, child):
                self.assertIs(type(item["PayloadVersion"]), int)
                self.assertEqual(item["PayloadVersion"], 1)
                self.assertEqual(uuid.UUID(item["PayloadUUID"]).version, 4)
                self.assertEqual(item["PayloadDisplayName"], spec.name)
                uuids.add(item["PayloadUUID"])
                ids.add(item["PayloadIdentifier"])
        self.assertEqual(len(uuids), len(SPECS) * 2)
        self.assertEqual(len(ids), len(SPECS) * 2)

    def test_single_provider(self):
        for _, _, _, _, dns in self.loaded:
            self.assertEqual(dns["DNSProtocol"], "HTTPS")
            self.assertEqual(urlsplit(dns["ServerURL"]),
                             ("https", "dns.adguard-dns.com", "/dns-query", "", ""))
            ips = [ipaddress.ip_address(ip) for ip in dns["ServerAddresses"]]
            self.assertEqual([ip.version for ip in ips], [4, 4, 6, 6])
            self.assertTrue(all(ip.is_global for ip in ips))
            self.assertEqual(len(set(ips)), 4)

    def test_no_global_dns_or_overlapping_suffixes(self):
        for spec, _, _, _, dns in self.loaded:
            suffixes = dns["SupplementalMatchDomains"]
            self.assertEqual(len(suffixes), len(spec.scope))
            self.assertEqual(len(set(suffixes)), len(suffixes))
            for suffix in suffixes:
                self.assertRegex(suffix, re.compile(r"^(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}$"))
                self.assertFalse(any(suffix.endswith("." + x) for x in suffixes))
                self.assertTrue(in_scope(suffix, spec.scope))
                self.assertTrue(in_scope("a.b." + suffix.upper() + ".", spec.scope))
                self.assertFalse(in_scope("not-" + suffix, spec.scope))
                self.assertFalse(in_scope(suffix + ".example.org", spec.scope))

    def test_scope_policy(self):
        self.assertEqual(len(SCOPE), 24)
        self.assertEqual(len(REWARD_SAFE_SCOPE), 10)
        self.assertIn("edge.ads.twitch.tv", SCOPE)
        self.assertIn("edge.ads.twitch.tv", REWARD_SAFE_SCOPE)
        self.assertNotIn("ads.mopub.com", SCOPE)
        self.assertTrue(set(REWARD_SAFE_SCOPE).issubset(set(SCOPE)))
        for rewarded_sdk in (
            "unityads.unity3d.com", "iads.unity3d.com", "mediation.unity3d.com",
            "applovin.com", "vungle.com", "admob.com", "doubleclick.net",
            "pagead2.googlesyndication.com", "maio.jp", "ads.inmobi.com",
            "chartboost.com", "adcolony.com", "supersonicads.com",
        ):
            self.assertNotIn(rewarded_sdk, REWARD_SAFE_SCOPE)

    def test_ordinary_names_not_in_scope(self):
        for host in ("example.org", "dns.adguard-dns.com", "accounts.google.com",
                     "www.youtube.com", "icloud.com", "apple.com", "unity3d.com",
                     "yahoo.co.jp", "twitter.com", "intranet.local", "google.com"):
            self.assertFalse(in_scope(host), host)

    def test_rejects_broader_scope_or_unrelated_payload(self):
        for spec in SPECS:
            for alteration in ("all", "other", "vpn", "locked", "duplicate"):
                with self.subTest(spec=spec.identifier, case=alteration):
                    profile = build(spec)
                    settings = profile["PayloadContent"][0]["DNSSettings"]
                    if alteration == "all":
                        del settings["SupplementalMatchDomains"]
                    elif alteration == "other":
                        settings["ServerURL"] = "https://resolver.invalid/dns-query"
                    elif alteration == "vpn":
                        profile["PayloadContent"].append({"PayloadType": "com.apple.vpn.managed"})
                    elif alteration == "locked":
                        profile["PayloadRemovalDisallowed"] = True
                    raw = plistlib.dumps(profile, sort_keys=False)
                    if alteration == "duplicate":
                        key = b"<key>ServerURL</key>"
                        raw = raw.replace(key, key + b"<string>https://resolver.invalid/</string>" + key)
                    with self.assertRaises(ValueError):
                        verify(raw, spec)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", action="store_true",
                        help="Write only the .mobileconfig and SHA256SUMS beside this script, then verify.")
    args = parser.parse_args()
    if args.build:
        for spec in SPECS:
            spec.path.write_bytes(encoded(spec))
        CHECKSUM.write_text(digest_lines(), encoding="utf-8")
    unittest.main(argv=[__file__], verbosity=2)
