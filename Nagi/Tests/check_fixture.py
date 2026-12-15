#!/usr/bin/env python3
"""Optional offline selector matching test. Requires cssselect2 + lxml."""
import json
from pathlib import Path
import cssselect2
from lxml import html

root=Path(__file__).resolve().parents[1]
selectors=[x["action"]["selector"] for x in json.loads((root/"Extension/blockerList.json").read_bytes()) if x["action"]["type"]=="css-display-none" and "if-domain" not in x["trigger"]]
doc=html.fromstring((root/"Tests/fixture.html").read_text(encoding="utf-8"))
tree=cssselect2.ElementWrapper.from_html_root(doc)
compiled=[s for css in selectors for s in cssselect2.compile_selector_list(css)]
def matches():
    return [e.etree_element for e in tree.iter_subtree() if any(s.test(e) for s in compiled)]
matched=matches()
assert len(matched)==1 and matched[0].text_content()=="見本広告"
matched[0].drop_tree()
assert not matches() and len(doc.xpath('//*[@id="keep"]'))==1
assert "この本文" in doc.text_content() and not doc.xpath('//div[normalize-space()="見本広告"]')
print(f"PASS: {len(compiled)} global CSS selectors, only the sample ad matched in the local fixture")
