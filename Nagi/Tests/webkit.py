#!/usr/bin/env python3
"""Isolated filter check with plain local HTTP proxy. Hosts are URL labels only."""
import tempfile,json,gi,threading,base64
from pathlib import Path
from urllib.parse import urlsplit
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
gi.require_version('WebKit2','4.1')
gi.require_version('Gtk','3.0')
from gi.repository import GLib,Gtk,WebKit2 as WK
SRC=Path(__file__).resolve().parents[1]
PRODUCTION=json.loads((SRC/'Extension/blockerList.json').read_bytes())
FIXTURE=(SRC/'Tests/fixture.html').as_uri()
trace=[]
server_content={}
pixel=base64.b64decode('R0lGODlhAQABAPAAAP///wAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw==')
class Probe(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_CONNECT(self):
  self.send_error(405)
 def do_GET(self):
  r=urlsplit(self.path)
  trace.append((r.netloc,r.path))
  data=server_content.get(r.path)
  if data is None:
   data=('text/plain',b'OK')
   if r.path.endswith('.js'):data=('application/javascript',b'void 0;')
   if r.path.endswith('.css'):data=('text/css',b'.probe{color:green}')
   if r.path.endswith('.html'):data=('text/html',b'<!doctype html><html><body><div class="advertisement">AD</div></body></html>')
   if r.path.endswith('.gif'):data=('image/gif',pixel)
  mime,b=data
  self.send_response(200)
  self.send_header('Content-Type',mime)
  self.send_header('Content-Length',str(len(b)))
  self.send_header('Cache-Control','no-store')
  self.send_header('Access-Control-Allow-Origin','*')
  self.end_headers()
  try:self.wfile.write(b)
  except (ConnectionResetError,BrokenPipeError):pass
class Server(ThreadingHTTPServer):
 request_queue_size=80
server=Server(('127.0.0.1',0),Probe)
threading.Thread(target=server.serve_forever,daemon=True).start()
proxy='http://127.0.0.1:'+str(server.server_port)
temp=tempfile.TemporaryDirectory()
store=WK.UserContentFilterStore.new(temp.name)
def finish_async(launch,secs=65):
 done=[]
 loop=GLib.MainLoop()
 def timer():
  done.append(TimeoutError())
  loop.quit()
  return False
 source=GLib.timeout_add_seconds(secs,timer)
 def resolve(v):
  done.append(v)
  loop.quit()
 launch(resolve)
 if not done:loop.run()
 if not done or isinstance(done[0],TimeoutError):raise TimeoutError('WebKit timed out')
 GLib.source_remove(source)
 if isinstance(done[0],Exception):raise done[0]
 return done[0]
def compile_list(name,rules):
 def start(resolve):
  def completed(store,res,*args):
   try:resolve(store.save_finish(res))
   except Exception as e:resolve(e)
  store.save(name,GLib.Bytes.new(json.dumps(rules).encode()),None,completed,None)
 return finish_async(start)
def script(v,js):
 def start(resolve):
  def completed(view,res,*args):
   try:resolve(view.evaluate_javascript_finish(res).to_string())
   except Exception as e:resolve(e)
  v.evaluate_javascript(js,-1,None,None,None,completed,None)
 return finish_async(start)
def pause(ms):
 def start(resolve):
  def ready():resolve(True);return False
  GLib.timeout_add(ms,ready)
 finish_async(start)
def make():
 db=WK.WebsiteDataManager.new_ephemeral()
 db.set_network_proxy_settings(WK.NetworkProxyMode.CUSTOM,WK.NetworkProxySettings.new(proxy,None))
 ctx=WK.WebContext.new_with_website_data_manager(db)
 view=WK.WebView.new_with_context(ctx)
 win=Gtk.Window()
 win.set_default_size(400,780)
 win.add(view)
 win.show_all()
 return win,view
window,web=make()
def load(url,rules=None,doc=None,wait=120):
 user=web.get_user_content_manager()
 user.remove_all_filters()
 if rules:user.add_filter(rules)
 trace.clear()
 if doc is not None:server_content[urlsplit(url).path]=('text/html; charset=utf-8',doc.encode())
 errs=[];hooks=[]
 def launch(resolve):
  def changed(view,kind):
   if kind==WK.LoadEvent.FINISHED:resolve(True)
  def failed(view,ev,uri,e):
   errs.append([uri,str(e)])
   return True
  hooks.append(web.connect('load-changed',changed))
  hooks.append(web.connect('load-failed',failed))
  web.load_uri(url)
 try:finish_async(launch)
 finally:
  for h in hooks:web.disconnect(h)
 pause(wait)
 return {'requests':list(trace),'errors':errs}

def check_video():
 import video as V
 scripts=[(SRC/'Video'/fn).read_text() for fn in ('background.js','skip.js')]
 def launch(case):
  def begin(resolve):
   def onload(view,kind):
    if kind==WK.LoadEvent.FINISHED:
     web.disconnect(signal)
     resolve(True)
   signal=web.connect('load-changed',onload)
   web.load_html(V.BASE+case[2],case[1])
  finish_async(begin)
  pause(12)
  assert script(web,'location.href')==case[1],script(web,'location.href')
  script(web,"("+V.SETUP+")();\n"+scripts[0]+"\n;true")
  if len(case)>4:script(web,case[4])
  script(web,scripts[1]+"\n;true")
  if len(case)>5:script(web,case[5])
 for case in V.CASES:
  launch(case)
  pause(120)
  r=json.loads(script(web,'JSON.stringify(('+V.RESULT+')())'))
  V.verify(case,r)
 print('PASS: video DOM simulation',len(V.CASES),'cases',flush=True)

def verify():
 print("WebKitGTK", WK.get_major_version(), WK.get_minor_version(), WK.get_micro_version(),flush=True)
 f=compile_list("prod",PRODUCTION)
 demo={"trigger":{"url-filter":".*","if-domain":["*example.org","*example.org."]},"action":{"type":"ignore-previous-rules"}}
 allow=compile_list("allow",PRODUCTION+[demo])
 for cfg,expected in [(None,'block'),(f,'none'),(None,'block')]:
  out=load(FIXTURE,cfg)
  assert not out['requests'] and not out['errors']
  assert script(web,'getComputedStyle(document.querySelector(".advertisement")).display')==expected
  assert script(web,'getComputedStyle(document.querySelector("#keep")).display')=='block'
 selectors=[r['action']['selector'] for r in PRODUCTION if r['action']['type']=='css-display-none']
 invalid=json.loads(script(web,'JSON.stringify('+json.dumps(selectors)+'.filter(s=>{try{document.querySelector(s);return false}catch(e){return true}}))'))
 assert not invalid,invalid[:8]
 print('PASS: offline page, all CSS rules parsed',len(selectors),flush=True)
 for host,expected in [('www.twitch.tv',[False,True]),('m.youtube.com',[True,False]),('www.other.test',[True,True])]:
  html='<div data-a-target="video-player"><video controls></video><button>Skip ad</button></div><div id="tw" data-test-selector="sda-wrapper">ad</div><ytm-ad-slot-renderer id="yt">ad</ytm-ad-slot-renderer>'
  load('http://'+host+'/display.html',f,html)
  result=json.loads(script(web,"JSON.stringify(['#tw','#yt','[data-a-target]','video','button'].map(s=>getComputedStyle(document.querySelector(s)).display!=='none'))"))
  assert result==expected+[True]*3,(host,result)
 print('PASS: separate Twitch / YouTube displays, player and button retained',flush=True)
 case=0
 def probe(host,urls,cfg=f,tag="img"):
  nonlocal case
  case+=1
  top='/start-'+str(case)+'.html'
  html='<!doctype html><meta charset="utf-8"><body><div class="advertisement">ad</div><p id="keep">normal</p>'
  html+='<iframe id="ok" src="http://player.example.test/watch.html?source=yads.c.yimg.jp/page"></iframe>'
  for x in urls:
   html+='<'+tag+' src="http://'+x+'"></'+tag+'>'
  response=load('http://'+host+top,cfg,html,wait=120)
  sent=set(response['requests'])
  assert not response["errors"] and (host,top) in sent,(host,top,response)
  assert script(web,'getComputedStyle(document.querySelector("#ok")).display')!='none'
  assert script(web,'getComputedStyle(document.querySelector("#keep")).display')=='block'
  shown=script(web,'getComputedStyle(document.querySelector(".advertisement")).display')!='none'
  return {url for url in urls if (url.split('/')[0],urlsplit('http://'+url).path) in sent},shown
 names=sorted(s for s in (SRC/'Rules/domains.txt').read_text().splitlines() if s and not s.startswith('#'))
 suites=[
  ('exact',[h+'/ad.gif' for h in names],False),
  ('subdomain',['sub.'+h+'/child.gif' for h in names],False),
  ('fully qualified',[h+'./dot.gif' for h in names],False),
  ('lookalike',[h+'.site.test/normal.gif' for h in names],True),
 ]
 for title,urls,visible in suites:
  for start in range(0,len(urls),28):
   batch=urls[start:start+28]
   if title=='exact':
    plain,shown=probe('read.example.net',batch,None)
    assert shown and plain==set(batch),(title,'missing controls',set(batch)-plain)
   seen,shown=probe('read.example.net',batch)
   assert not shown
   assert seen==(set(batch) if visible else set()),(title,seen,set(batch)-seen)
  print('PASS:',title,len(urls),flush=True)
 for line in (SRC/'Rules/site-pairs.txt').read_text().splitlines():
  if not line or line.startswith('#'):continue
  parent,target=line.split()
  ad=target+'/ad.gif'
  safe='img.'+parent+'/content.gif'
  assert probe('www.'+parent,[ad,safe])[0]=={safe},target
 print('PASS: eight targeted sites',flush=True)
 twitch='edge.ads.twitch.tv/'
 ads=[twitch+path for path in ('ads','ads?test=1','ads/unit.gif','2018-01-01/ads','2018-01-01/3p/ads','2018-01-01/3p/ads/start')]
 keep=[twitch+path for path in ('adsettings','ads-preview','2018-01-01/ads-help','2018-01-01/config')]+['usher.ttvnw.net/live.m3u8','gql.twitch.tv/gql','static.twitchcdn.net/content.js']
 assert probe('www.twitch.tv',ads+keep,None)[0]==set(ads+keep)
 for tag in ('img','script','iframe'):
  seen,_=probe('www.twitch.tv',ads+keep,f,tag)
  assert seen==set(keep),(tag,seen)
 assert probe('twitch.tv.test',ads)[0]==set(ads)
 for host in ('example.org','a.example.org','example.org.','a.example.org.','anotherexample.org','example.org.test'):
  blocked=['doubleclick.net/creative.gif','ads.yahoo.co.jp/ad.gif','googleads.g.doubleclick.net:8080/a.gif']
  allowed=host.rstrip('.') in ('example.org','a.example.org')
  seen,shown=probe(host,blocked,allow)
  assert seen==(set(blocked) if allowed else set()) and shown==allowed,(host,seen,shown)
 # An ad host opened as a page is allowed. A child frame from another site is blocked.
 probe('googleads.g.doubleclick.net',[],f)
 assert not probe('test.example.net',['doubleclick.net/test.html'],f,'iframe')[0]
 page='<script>fetch("http://doubleclick.net/raw").catch(()=>{});fetch("http://normal.example.test/ok").catch(()=>{})</script>'
 for cfg in (None,f):
  out=load('http://test.example.net/fetch.html',cfg,page,300)
  assert ('normal.example.test','/ok') in out['requests']
  assert (('doubleclick.net','/raw') in out['requests']) == (cfg is None)
 print('PASS: Twitch endpoints, ordinary content, exception boundaries, child vs top, fetch',flush=True)
if __name__=='__main__':
 try:
  verify()
  check_video()
 finally:
  window.destroy()
  server.shutdown()
