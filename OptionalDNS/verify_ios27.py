"""Rebuild or verify Nagi's optional local declarations profiles. No network or installation."""
import argparse
import hashlib
import json
import plistlib
import unittest
from dataclasses import dataclass
from pathlib import Path
import verify_profile as legacy

D = Path(__file__).resolve().parent / "iOS27"
FILE = D / "Nagi-LimitedDNS-iOS27.mobileconfig"
CONFIG_ID = "34756C3E-2486-4A74-819F-60EC7117D0E9"
DISPLAY = "凪 | 限定DNS（iOS 27以降・試験版）"


@dataclass(frozen=True)
class DeclarativeSpec:
    file: Path
    activation_json: str
    dns_json: str
    display: str
    detail: str
    identifier: str
    root_uuid: str
    child_uuid: str
    activation_id: str
    activation_token: str
    config_id: str
    config_token: str
    legacy_spec: legacy.ProfileSpec


STANDARD_SPEC = DeclarativeSpec(
    file=FILE,
    activation_json="Activation.json",
    dns_json="DNSSettings.json",
    display=DISPLAY,
    detail=(
        f"個人用・未署名。指定{len(legacy.SCOPE)}ドメインとその配下へのDNS問い合わせをAdGuard DNSに送ります。"
        "Wi-Fiとモバイル通信が対象です。通常のDNSへの自動切り替えは行いません。"
        "一部の接続や報酬広告が使えないときは、このプロファイルだけを削除してください。"
    ),
    identifier="local.nagi.limiteddns.ios27",
    root_uuid="2FDCE64C-A5C2-483D-8471-736B98D3C19F",
    child_uuid="90C2D9F7-777C-4EDD-9C36-2C56085566B8",
    activation_id="C97B321E-3469-4E5A-9D72-3C097002D256",
    activation_token="E9B42986-5AA8-4F3B-ABEF-B11E321413D1",
    config_id=CONFIG_ID,
    config_token="1E4845F0-A635-40E9-A07B-8E46EF516411",
    legacy_spec=legacy.STANDARD_SPEC,
)

REWARD_SAFE_SPEC = DeclarativeSpec(
    file=D / "Nagi-LimitedDNS-RewardSafe-iOS27.mobileconfig",
    activation_json="Activation-RewardSafe.json",
    dns_json="DNSSettings-RewardSafe.json",
    display="凪 | 限定DNS（リワード温存版・iOS 27以降）",
    detail=(
        f"個人用・未署名。リワード動画広告とGoogle AdMob系を除いた指定{len(legacy.REWARD_SAFE_SCOPE)}ドメインとその配下への"
        "DNS問い合わせをAdGuard DNSに送ります。Wi-Fiとモバイル通信が対象です。"
        "一部の接続に影響するときは、このプロファイルだけを削除してください。"
    ),
    identifier="local.nagi.limiteddns.rewardsafe.ios27",
    root_uuid="B38E1D45-9A62-4F18-A7C3-6E2D5B8A4C91",
    child_uuid="E42A7C96-3F50-4D29-B814-7A3C6E9F2D05",
    activation_id="5B3F9C10-7D42-4A86-9E15-8C4A2B6D3F70",
    activation_token="A62D4E89-1B07-4C35-8F92-4E7C1D5A9B64",
    config_id="9A4E2F18-6C3B-4B71-8D25-3F7C1E90A422",
    config_token="D17B8A34-5E29-4F0C-B648-2A9E4C715D03",
    legacy_spec=legacy.REWARD_SAFE_SPEC,
)

SPECS = (STANDARD_SPEC, REWARD_SAFE_SPEC)


def encoded(obj):
    return json.dumps(obj, ensure_ascii=False, indent=2).encode("utf-8") + b"\n"


def declarations(spec: DeclarativeSpec = STANDARD_SPEC):
    activation = {
        "Type": "com.apple.activation.simple",
        "Identifier": spec.activation_id,
        "ServerToken": spec.activation_token,
        "Payload": {"StandardConfigurations": [spec.config_id]},
    }
    configuration = {
        "Type": "com.apple.configuration.network.dns-settings",
        "Identifier": spec.config_id,
        "ServerToken": spec.config_token,
        "Payload": {
            "VisibleName": spec.display,
            "DNSSettings": {
                "DNSProtocol": "HTTPS",
                "ServerURL": legacy.RESOLVER,
                "ServerAddresses": list(legacy.ADDRESSES),
                "SupplementalMatchDomains": list(spec.legacy_spec.scope),
                "AllowFailover": False,
            },
        },
    }
    return {spec.activation_json: encoded(activation), spec.dns_json: encoded(configuration)}


def build(spec: DeclarativeSpec = STANDARD_SPEC):
    shared = {"PayloadVersion": 1, "PayloadDisplayName": spec.display, "PayloadDescription": spec.detail}
    payload = {
        **shared,
        "PayloadType": "com.apple.declarations",
        "PayloadIdentifier": spec.identifier + ".declarations",
        "PayloadUUID": spec.child_uuid,
        "Declarations": list(declarations(spec).values()),
    }
    root = {
        **shared,
        "PayloadType": "Configuration",
        "PayloadIdentifier": spec.identifier,
        "PayloadUUID": spec.root_uuid,
        "PayloadRemovalDisallowed": False,
        "PayloadContent": [payload],
    }
    return plistlib.dumps(root, fmt=plistlib.FMT_XML, sort_keys=False)


def digest_bytes():
    return "".join(
        hashlib.sha256(spec.file.read_bytes()).hexdigest() + "  " + spec.file.name + "\n"
        for spec in SPECS
    ).encode("utf-8")


def verify(data, spec: DeclarativeSpec = STANDARD_SPEC):
    if data != build(spec):
        raise ValueError("DNS設定の不一致")
    return plistlib.loads(data)


class DNS27(unittest.TestCase):
    def test_only_local_declarations(self):
        self.assertEqual({p.name for p in D.glob("*.mobileconfig")}, {s.file.name for s in SPECS})
        for spec in SPECS:
            root = verify(spec.file.read_bytes(), spec)
            self.assertFalse(root["PayloadRemovalDisallowed"])
            child, = root["PayloadContent"]
            self.assertEqual(child["PayloadType"], "com.apple.declarations")
            self.assertEqual(child["Declarations"], list(declarations(spec).values()))
            act, dns = map(json.loads, child["Declarations"])
            self.assertEqual(act["Type"], "com.apple.activation.simple")
            self.assertEqual(act["Payload"], {"StandardConfigurations": [dns["Identifier"]]})
            self.assertEqual(dns["Type"], "com.apple.configuration.network.dns-settings")
            self.assertEqual(set(dns["Payload"]), {"VisibleName", "DNSSettings"})

    def test_unchanged_scope(self):
        for spec in SPECS:
            profile = verify(spec.file.read_bytes(), spec)
            new = json.loads(profile["PayloadContent"][0]["Declarations"][1])["Payload"]["DNSSettings"]
            self.assertIs(new.pop("AllowFailover"), False)
            old = legacy.verify(spec.legacy_spec.path.read_bytes(), spec.legacy_spec)["PayloadContent"][0]["DNSSettings"]
            self.assertEqual(new, old)
            self.assertEqual(len(new["SupplementalMatchDomains"]), len(spec.legacy_spec.scope))
            self.assertNotIn("", new["SupplementalMatchDomains"])

    def test_companions(self):
        for spec in SPECS:
            for name, data in declarations(spec).items():
                self.assertEqual((D / name).read_bytes(), data)
        self.assertEqual((D / "SHA256SUMS").read_bytes(), digest_bytes())

    def test_changed_data_rejected(self):
        for spec in SPECS:
            profile = plistlib.loads(spec.file.read_bytes())
            child = profile["PayloadContent"][0]
            obj = json.loads(child["Declarations"][1])
            del obj["Payload"]["DNSSettings"]["SupplementalMatchDomains"]
            child["Declarations"][1] = encoded(obj)
            with self.assertRaises(ValueError):
                verify(plistlib.dumps(profile, sort_keys=False), spec)


if __name__ == "__main__":
    args = argparse.ArgumentParser()
    args.add_argument("--build", action="store_true")
    if args.parse_args().build:
        D.mkdir(exist_ok=True)
        for spec in SPECS:
            spec.file.write_bytes(build(spec))
            for name, data in declarations(spec).items():
                (D / name).write_bytes(data)
        (D / "SHA256SUMS").write_bytes(digest_bytes())
    unittest.main(argv=[__file__], verbosity=2)
