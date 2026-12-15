#!/usr/bin/env python3
"""Generate a SideStore / AltStore 2.0 compatible source.json from a built IPA."""
import argparse
import json
import plistlib
import zipfile
from datetime import datetime, timezone
from pathlib import Path


def read_bundle_id(ipa_path: Path) -> str:
    with zipfile.ZipFile(ipa_path, "r") as zf:
        raw = zf.read("Payload/Nagi.app/Info.plist")
    plist = plistlib.loads(raw)
    bundle_id = plist.get("CFBundleIdentifier")
    if not isinstance(bundle_id, str) or not bundle_id:
        raise ValueError("CFBundleIdentifier missing in Payload/Nagi.app/Info.plist")
    return bundle_id


def build_release_notes(bundled_path: Path) -> str:
    data = json.loads(bundled_path.read_text(encoding="utf-8"))
    sources = data.get("sources", {})
    el = sources.get("easylist", {}).get("version", "?")
    ep = sources.get("easyprivacy", {}).get("version", "?")
    jp = sources.get("japanese", {}).get("version", "?")
    net = data.get("network", 0)
    css = data.get("cosmetic", 0)
    return (
        f"同梱ルール: 通信 {net:,} 件 / 広告枠非表示 {css:,} 件\n"
        f"EasyList: {el}\n"
        f"EasyPrivacy: {ep}\n"
        f"AdGuard 日本語: {jp}"
    )


def make_source(
    repo: str,
    tag: str,
    version: str,
    build_version: str,
    ipa_path: Path,
    bundled_path: Path,
) -> dict:
    bundle_id = read_bundle_id(ipa_path)
    owner = repo.split("/", 1)[0]
    icon_url = f"https://github.com/{repo}/releases/latest/download/Nagi.png"
    download_url = f"https://github.com/{repo}/releases/download/{tag}/{ipa_path.name}"
    now_iso = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    return {
        "name": "Nagi Local",
        "identifier": f"{bundle_id}.source",
        "subtitle": "Safari用広告ブロッカー（個人ビルド）",
        "description": "GitHub Actionsで自動ビルドされた Nagi Local の配信ソースです。",
        "iconURL": icon_url,
        "website": f"https://github.com/{repo}",
        "tintColor": "#087578",
        "apps": [
            {
                "name": "Nagi Local",
                "bundleIdentifier": bundle_id,
                "developerName": owner,
                "subtitle": "Safari用広告ブロッカー＆動画スキップ",
                "localizedDescription": (
                    "iOS Safari向けの広告ブロッカー（Nagi）と、"
                    "YouTube等のスキップボタン補助機能拡張（Nagi Video）を同梱しています。"
                ),
                "iconURL": icon_url,
                "tintColor": "#087578",
                "versions": [
                    {
                        "version": version,
                        "buildVersion": str(build_version),
                        "date": now_iso,
                        "localizedDescription": build_release_notes(bundled_path),
                        "downloadURL": download_url,
                        "size": ipa_path.stat().st_size,
                        "minOSVersion": "17.0",
                    }
                ],
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {},
                },
            }
        ],
        "news": [],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build-version", required=True)
    parser.add_argument("--ipa", required=True, type=Path)
    parser.add_argument("--bundled", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    payload = make_source(
        repo=args.repo,
        tag=args.tag,
        version=args.version,
        build_version=args.build_version,
        ipa_path=args.ipa,
        bundled_path=args.bundled,
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
