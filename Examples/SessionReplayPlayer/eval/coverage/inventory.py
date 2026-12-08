import json,re,csv,concurrent.futures as cf
from crawl import get
raw=json.load(open('raw.json')); det={x['page']:x for x in json.load(open('detail.json'))}
def kind(x):
  m=re.match(r'\s*(?:@\w+\s+)?(?:nonisolated\s+)?(class|struct|protocol|enum|func|var|init)\b',x.get('fragments') or '')
  return m.group(1) if m else None
FUNC_TOPICS=re.compile(r'^(animations|drawing-and-graphics|images|view-styles|text-input-and-output / (Controlling text style|Formatting|Limiting|Managing text layout|Setting a font|Adjusting text size|Rendering text)|view-configuration / (Hiding|Redacting|Detecting)|lists / (Configuring (backgrounds|separators|a list|rows|headers|a section)|Displaying a badge|Refreshing|Disclosing)|modal-presentations / (Adapting|Configuring a dialog|Configuring a sheet|Presenting an|Showing a|Styling a sheet|Getting confirmation)|navigation / (Configuring|Presenting|Setting titles|Stacking)|toolbars / (Configuring|Minimizing|Populating a toolbar|Setting toolbar|Styling|Setting the toolbar)|scroll-views|layout-fundamentals / Layering|layout-adjustments / Staying|menus-and-commands / (Creating|Showing)|controls-and-indicators|search|tables|technology-specific-views / (Displaying (web|media)|Getting location))')
funcs={}
for x in raw:
  if x['framework']=='SwiftUI' and kind(x)=='func' and FUNC_TOPICS.search(x['topic']): funcs.setdefault(x['page'],x)
def plat(page):
  p=get('/documentation/'+page); ios=[pl for pl in p.get('metadata',{}).get('platforms',[]) if pl.get('name') in ('iOS','iPadOS')]
  return (ios[0].get('introducedAt'), bool(ios[0].get('deprecated'))) if ios else (None,None)
with cf.ThreadPoolExecutor(16) as ex: pl=dict(zip(funcs, ex.map(plat, funcs)))
# superclass chains
byname={x['title']:x for x in det.values()}
def chain(t):
  out=[];
  while t in byname and byname[t]['rel'].get('inheritsFrom'):
    t=byname[t]['rel']['inheritsFrom'][0]; out.append(t)
    if len(out)>12: break
  return out
rows=[]
def add(fw,cat,x,ios,dep):
  rows.append({'component':x['title'],'framework':fw,'category':cat,'doc_topic':x['topic'],'ios':ios or '','deprecated':'yes' if (dep or x.get('deprecated')) else '','doc':'https://developer.apple.com/documentation/'+x['page']})
seen=set()
for x in det.values():
  if x['title'] in seen: continue
  k=x['kind2']; ch=chain(x['title']); conf=set(x['rel'].get('conformsTo',[]))
  fw='SwiftUI' if x['framework']=='SwiftUI' else ('UIKit' if x['framework']=='UIKit' else x['page'].split('/')[0])
  if x['ios'] is None: continue
  cat=None
  if k=='class' and ('UIViewController' in ch or x['title']=='UIViewController'): cat='view controller'
  elif k=='class' and ('UIView' in ch or x['title']=='UIView'): cat='control' if 'UIControl' in ch else 'view'
  elif k=='class' and ('UIBarItem' in ch or 'CALayer' in ch or x['title'] in ('UIMenu','UIAction','UIVisualEffect','UIBlurEffect','UIVibrancyEffect','UIGlassEffect','UIGlassContainerEffect','UIColorEffect','UIImage','UIColor','UIFont')): cat='layer' if 'CALayer' in ch else 'bar item / effect'
  elif k=='struct' and fw in ('UIKit',) and re.search(r'Configuration$',x['title']): cat='configuration'
  elif k=='struct' and 'View' in conf: cat='shape' if 'Shape' in conf else 'view'
  elif k=='struct' and any(c.endswith('Style') and c!='ShapeStyle' for c in conf): cat='style'
  elif k=='struct' and 'ShapeStyle' in conf: cat='shape style'
  elif k=='struct' and fw=='charts' and ('ChartContent' in conf): cat='chart mark'
  if cat: seen.add(x['title']); add(fw,cat,x,x['ios'],x['ios_deprecated'])
for page,x in funcs.items():
  ios,dep=pl[page]
  if ios is None: continue
  add('SwiftUI','modifier',x,ios,dep)
for x in list(det.values()):
  if x['kind2']=='protocol' and x['framework']=='SwiftUI' and x['title'].endswith('Style') and x['title'] not in ('ShapeStyle',):
    p=get('/documentation/'+x['page']); refs=p.get('references',{})
    for s_ in p.get('relationshipsSections',[]):
      if s_.get('type')!='conformingTypes': continue
      for i in s_['identifiers']:
        r=refs.get(i,{}); url=r.get('url','')
        if not url.startswith('/documentation/swiftui/'): continue
        if r.get('title') in seen: continue
        ios,dep=plat(url[len('/documentation/'):])
        if ios is None: continue
        seen.add(r.get('title'))
        add('SwiftUI','style',{'title':r.get('title'),'topic':'view-styles / '+x['title'],'page':url[len('/documentation/'):]},ios,dep)
for fw,page,cat in [('MapKit','mapkit/mkmapview','view'),('MapKit','mapkit/map','view'),('AVKit','avkit/avplayerviewcontroller','view controller'),('AVFoundation','avfoundation/avplayerlayer','layer'),('AVKit','avkit/videoplayer','view'),('WebKit','webkit/wkwebview','view'),('WebKit','webkit/webview-swift.struct','view'),('PhotosUI','photosui/phpickerviewcontroller','view controller'),('QuartzCore','quartzcore/cashapelayer','layer'),('QuartzCore','quartzcore/cagradientlayer','layer'),('QuartzCore','quartzcore/caemitterlayer','layer'),('QuartzCore','quartzcore/careplicatorlayer','layer'),('QuartzCore','quartzcore/catextlayer','layer'),('QuartzCore','quartzcore/catransformlayer','layer'),('QuartzCore','quartzcore/calayer','layer'),('Charts','charts/chart','view')]:
  p=get('/documentation/'+page); t=p.get('metadata',{}).get('title')
  if not t or t in seen: continue
  ios,dep=plat(page); seen.add(t); add(fw,cat,{'title':t,'topic':'framework integration','page':page},ios,dep)
rows=[r for r in rows if r['deprecated']!='yes']
rows.sort(key=lambda r:(r['framework'],r['category'],r['component']))
w=csv.DictWriter(open('inventory.csv','w'),fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
import collections; print(len(rows)); print(collections.Counter((r['framework'],r['category']) for r in rows))
