"""Crawl Apple's documentation JSON for UIKit and SwiftUI view/control/modifier symbols."""
import json, os, sys, urllib.request, hashlib, concurrent.futures as cf
BASE="https://developer.apple.com/tutorials/data"
CACHE=os.path.join(os.path.dirname(__file__),"cache")
def get(path):
    f=os.path.join(CACHE,hashlib.md5(path.encode()).hexdigest()+".json")
    if os.path.exists(f): return json.load(open(f))
    try:
        with urllib.request.urlopen(BASE+path+".json",timeout=30) as r: d=json.load(r)
    except Exception as e:
        d={"error":str(e)}
    json.dump(d,open(f,"w")); return d
ROOTS={
 "UIKit":["uikit/views-and-controls","uikit/view-controllers","uikit/menus-and-shortcuts","uikit/images-and-pdf","uikit/text-display-and-fonts","uikit/keyboards-and-input","uikit/appearance-customization","uikit/collection-views","uikit/table-views","uikit/drawing"],
 "SwiftUI":["swiftui/view-configuration","swiftui/view-styles","swiftui/animations","swiftui/text-input-and-output","swiftui/images","swiftui/controls-and-indicators","swiftui/menus-and-commands","swiftui/shapes","swiftui/drawing-and-graphics","swiftui/lists","swiftui/tables","swiftui/view-groupings","swiftui/scroll-views","swiftui/navigation","swiftui/modal-presentations","swiftui/toolbars","swiftui/search","swiftui/technology-specific-views","swiftui/layout-fundamentals","swiftui/layout-adjustments","swiftui/uikit-integration","swiftui/view-fundamentals"],
 "Other":["mapkit/mkmapview","avkit/avplayerviewcontroller","avfoundation/avplayerlayer","charts","mapkit/map","avkit/videoplayer","webkit/wkwebview","photosui/phpickerviewcontroller","quartzcore/cashapelayer","quartzcore/cagradientlayer","quartzcore/caemitterlayer","quartzcore/careplicatorlayer","quartzcore/catextlayer","quartzcore/catransformlayer"],
}
out=[]
seen=set()
def walk(framework,path,topic,depth):
    if (path,topic) in seen or depth>2: return
    seen.add((path,topic))
    d=get("/documentation/"+path)
    if "error" in d: print("ERR",path,file=sys.stderr); return
    refs=d.get("references",{})
    meta=d.get("metadata",{})
    out.append({"framework":framework,"page":path,"topic":topic,"title":meta.get("title"),"role":meta.get("role"),"kind":meta.get("symbolKind"),
                "platforms":[(p.get("name"),p.get("introducedAt"),p.get("deprecated",False)) for p in meta.get("platforms",[])]})
    for s in d.get("topicSections",[]):
        for i in s.get("identifiers",[]):
            r=refs.get(i,{}); url=r.get("url","")
            if not url.startswith("/documentation/"): continue
            sub=url[len("/documentation/"):]
            role=r.get("role"); kind=r.get("kind")
            if role in ("collection","collectionGroup","article") and depth<2 and kind!="article":
                walk(framework,sub,topic+" / "+s.get("title",""),depth+1)
            elif role=="symbol":
                out.append({"framework":framework,"page":sub,"topic":topic+" / "+s.get("title",""),"title":r.get("title"),"role":role,"kind":r.get("type") or kind,
                            "fragments":"".join(x.get("text","") for x in r.get("fragments",[])),"abstract":"".join(x.get("text","") for x in r.get("abstract",[]) if isinstance(x,dict)),"deprecated":r.get("deprecated",False)})
            elif role in ("collectionGroup",) :
                walk(framework,sub,topic+" / "+s.get("title",""),depth+1)
if __name__=="__main__":
  for fw,paths in ROOTS.items():
    for p in paths: walk(fw,p,p.split("/")[-1],0)
  json.dump(out,open(os.path.join(os.path.dirname(__file__),"raw.json"),"w"),indent=0)
  print(len(out))
