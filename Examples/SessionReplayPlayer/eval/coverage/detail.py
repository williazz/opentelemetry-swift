import json,re,concurrent.futures as cf
from crawl import get  # noqa
d=json.load(open('raw.json'))
def kind(x):
  m=re.match(r'\s*(?:@\w+\s+)?(class|struct|protocol|enum|func|var|init)\b',x.get('fragments') or '')
  return m.group(1) if m else None
todo=[x for x in d if kind(x) in ('class','struct','protocol')]
def one(x):
  p=get('/documentation/'+x['page'])
  meta=p.get('metadata',{})
  ios=[pl for pl in meta.get('platforms',[]) if pl.get('name') in ('iOS','iPadOS')]
  rel={}
  refs=p.get('references',{})
  for s in p.get('relationshipsSections',[]):
    rel[s.get('type')]=[refs.get(i,{}).get('title',i.split('/')[-1]) for i in s.get('identifiers',[])]
  x['kind2']=kind(x); x['ios']=ios[0].get('introducedAt') if ios else None; x['ios_deprecated']=bool(ios and ios[0].get('deprecated')); x['rel']=rel
  return x
with cf.ThreadPoolExecutor(16) as ex: res=list(ex.map(one,todo))
json.dump(res,open('detail.json','w'))
print(len(res))
