#!/usr/bin/env python3
"""Synthetic DOM checks with Playwright and local Chromium. All requests are intercepted."""
import os
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / 'Video'
Y = 'https://www.youtube.com/watch?v=fixture'
T = 'https://www.twitch.tv/fixture'
BASE = '<!doctype html><meta charset="utf-8"><style>button{min-width:104px;height:44px}video{display:block;height:40px}</style>'
YT = '<div class="html5-video-player ad-showing"><video></video><button class="ytp-skip-ad-button" aria-label="Skip ad">Skip ad</button></div>'
TW = '<div data-a-target="video-player"><video></video><div role="alert"><button aria-labelledby="first second"></button><span id="first">広告を</span><span id="second">スキップ</span></div></div>'
SETUP = """() => {
    window.result = {clicks:0, calls:[], native:[], events:[]};
    window.granted = true;
    window.delay = 5;
    document.addEventListener("click", e=>{e.preventDefault(); result.clicks++;});
    const video = document.querySelector('video');
    for(const event of ["volumechange","ratechange","seeking","pause","play"]) video?.addEventListener(event,()=>result.events.push(event));
    window.browser = {runtime:{
        id: "test-extension",
        onMessage:{ addListener: fn => window.receive = fn },
        async sendNativeMessage(id, data) {
            result.native.push(data);
            if (granted === "error") throw Error("unavailable");
            await new Promise(resolve => setTimeout(resolve,delay));
            return {enabled:granted};
        },
        async sendMessage(message) {
            result.calls.push(message);
            return receive(message,{url:location.href,id:"test-extension",frameId:0});
        }
    }};
}"""
CASES = [
 ('youtube',Y,YT,True),
 ('youtube mobile','https://m.youtube.com/shorts/1',YT.replace('Skip ad','スキップ'),True),
 ('twitch',T,TW,True),
 ('twitch mobile','https://m.twitch.tv/test',TW.replace('aria-labelledby="first second"','aria-label="Skip Ad"'),True),
 ('off',Y,YT,False,'granted=false'),
 ('native failure',Y,YT,False,'granted="error"'),
 ('wrong reply',Y,YT,False,'granted="yes"'),
 ('unrelated site','https://www.youtube.com.fixture.test/watch',YT,False),
 ('bad scheme','http://www.youtube.com/watch',YT,False),
 ('bad port','https://www.youtube.com:4000/watch',YT,False),
 ('home','https://www.youtube.com/',YT,False),
 ('regular player',Y,YT.replace(' ad-showing',''),False),
 ('no media',Y,YT.replace('<video></video>',''),False),
 ('form',Y,'<form>'+YT+'</form>',False),
 ('link',Y,'<a href="/leave">'+YT+'</a>',False),
 ('ambiguous',Y,YT+YT,False),
 ('disabled',Y,YT.replace('<button','<button disabled'),False),
 ('aria disabled',Y,YT.replace('<button','<button aria-disabled="true"'),False),
 ('covered',Y,YT+'<div style="position:fixed;inset:0;background:white"></div>',False),
 ('invisible',Y,'<div style="opacity:0">'+YT+'</div>',False),
 ('off-screen',Y,'<div style="margin-top:1200px">'+YT+'</div>',False),
 ('dialog',Y,YT+'<aside aria-modal="true"></aside>',False),
 ('misleading text',Y,YT.replace('>Skip ad<','>Buy now<'),False),
 ('missing label',T,TW.replace('first second','first missing'),False),
 ('not an ad',T,TW.replace('role="alert"','role="menu"'),False),
 ('countdown',T,TW.replace('スキップ','スキップ 5秒'),False),
 ('wrong label',T,TW.replace('広告を','次へ'),False),
 ('removed mid-reply',Y,YT,False,'delay=45','document.querySelector("button").remove()'),
 ('state changed mid-reply',Y,YT,False,'delay=45','document.querySelector(".ad-showing").classList.remove("ad-showing")'),
 ('route changed mid-reply',Y,YT,False,'delay=45','history.replaceState(null,"","/watch?v=other")'),
 ('hidden mid-reply',Y,YT,False,'delay=45','dispatchEvent(new Event("pagehide"))'),
]

def verify(case, r):
    name,url,doc,yes = case[:4]
    assert r['clicks'] == int(yes), (name,r)
    assert not r['events'] and not r['mediaChanged'], (name,r)
    assert set(r["calls"]) <= {"nagi-video-enabled"}, (name,r)
    for data in r['native']:
        assert data == {"kind":"nagi-video","host":url.split('/')[2]}, (name,data)
    if yes: assert len(r['native']) == 1, (name,r)

RESULT = """() => {
    const v=document.querySelector("video");
    return {...result,mediaChanged:Boolean(v && (v.muted || v.playbackRate!==1 || v.currentTime!==0 || v.hidden || getComputedStyle(v).display==="none"))};
}"""

def main():
    from playwright.sync_api import sync_playwright
    scripts = [(ROOT/f).read_text(encoding='utf-8') for f in ('background.js','skip.js')]
    with sync_playwright() as api:
        path = os.environ.get('CHROMIUM') or shutil.which('chromium')
        browser = api.chromium.launch(executable_path=path, headless=True)
        page = browser.new_page(viewport={"width":390, "height":800})
        errors=[]
        page.on('pageerror',lambda e:errors.append(str(e)))
        def route(request):
            if request.request.is_navigation_request():
                request.fulfill(status=200, content_type='text/html; charset=utf-8',body=BASE+body)
            else: request.abort()
        page.route('**/*',route)
        def launch(case):
            page.goto(case[1])
            page.evaluate(SETUP)
            page.add_script_tag(content=scripts[0])
            if len(case)>4: page.evaluate(case[4])
            page.add_script_tag(content=scripts[1])
            if len(case)>5: page.evaluate(case[5])
        for case in CASES:
            body = case[2]
            launch(case)
            page.wait_for_timeout(95)
            verify(case,page.evaluate(RESULT))
        body=YT
        launch(CASES[0])
        page.wait_for_timeout(3550)
        assert page.evaluate("result.clicks") == 2
        # A settings change must take effect on the retry.
        launch(CASES[0])
        page.wait_for_timeout(100)
        page.evaluate("granted=false")
        page.wait_for_timeout(2500)
        assert page.evaluate("result.clicks") == 1
        body=YT.replace('<button','<button disabled')
        launch(CASES[0])
        page.evaluate('document.querySelector("button").disabled=false')
        page.wait_for_timeout(1100)
        assert page.evaluate("result.clicks") == 1
        for sender in [{"url":T,"frameId":1},{"url":Y,"id":"other"},{"url":"https://notyoutube.com/"},{"url":"file:///tmp/x"},{}]:
            assert page.evaluate("(s)=>receive('nagi-video-enabled',s)",sender) is False
        assert not errors,errors
        browser.close()
        print(f"PASS: {len(CASES)} video DOM cases, 3 timing checks, 5 sender checks")
if __name__=='__main__': main()
