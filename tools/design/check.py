import json, pathlib, re, sys, math
# Repo root is two levels up from tools/design/check.py.
REPO = pathlib.Path(__file__).resolve().parents[2]
DEFAULT = sorted((REPO / "themes").glob("*/*.tctheme.json")) + sorted((REPO / "examples").glob("*.tctheme.json"))
METRICS = pathlib.Path(__file__).resolve().parent / "metrics.json"
def rgb(h):
    h = h.lstrip("#");  h = "".join(ch*2 for ch in h) if len(h)==3 else h
    return tuple(int(h[i:i+2],16)/255 for i in (0,2,4))
def lin(v): return v/12.92 if v<=0.04045 else ((v+0.055)/1.055)**2.4
def unlin(v): v=min(max(v,0),1); return 12.92*v if v<=0.0031308 else 1.055*v**(1/2.4)-0.055
def lum(h): r,g,b=[lin(x) for x in rgb(h)]; return 0.2126*r+0.7152*g+0.0722*b
def cr(a,b): la,lb=sorted([lum(a),lum(b)],reverse=True); return (la+0.05)/(lb+0.05)
def lab_from_lin(r,g,b):
    X=(0.4124*r+0.3576*g+0.1805*b)/0.95047; Y=0.2126*r+0.7152*g+0.0722*b; Z=(0.0193*r+0.1192*g+0.9505*b)/1.08883
    f=lambda t: t**(1/3) if t>0.008856 else 7.787*t+16/116
    return (116*f(Y)-16, 500*(f(X)-f(Y)), 200*(f(Y)-f(Z)))
def lab(h): return lab_from_lin(*[lin(x) for x in rgb(h)])
def de(a,b): return math.dist(a,b)
M_DEU=((0.367322,0.860646,-0.227968),(0.280085,0.672501,0.047413),(-0.011820,0.042940,0.968881))  # Machado 2009, severity 1.0
M_PRO=((0.152286,1.052583,-0.204868),(0.114503,0.786281,0.099216),(-0.003882,-0.048116,1.051998))
def sim(h,M):
    l=[lin(x) for x in rgb(h)]
    out=[max(0,min(1,sum(M[i][j]*l[j] for j in range(3)))) for i in range(3)]
    return lab_from_lin(*out)
HUES=["red","green","yellow","blue","purple","cyan"]
WARN=[]
BG_TOKENS=("Selection","ListPredictionSelected")          # module emits these as background escapes
MUTED_TOKENS=("Comment","InlinePrediction","ContinuationPrompt")
MAIN_TOKENS=("Emphasis","Error","Default","Keyword","String","Operator","Variable","Command","Parameter","Type","Number","Member","ListPrediction")
def check(doc):
    c=doc["colors"]; bg=c["background"]; fg=c["foreground"]; tone=doc["metadata"]["tone"]
    fails=[]; nums={}
    nums["fg"]=cr(fg,bg); 
    if nums["fg"]<7: fails.append(f"fg {nums['fg']:.2f}<7")
    slots=HUES+["bright"+h[0].upper()+h[1:] for h in HUES]
    slots+= (["black"] if tone=="light" else ["white"])  # non-exempt neutral
    ansi={s:cr(c[s],bg) for s in slots}; nums["ansi"]=ansi
    for s,v in ansi.items():
        if v<4.5: fails.append(f"{s} {v:.2f}<4.5")
    nums["brightBlack"]=cr(c["brightBlack"],bg)
    if nums["brightBlack"]<3: fails.append(f"brightBlack {nums['brightBlack']:.2f}<3")
    tok=doc.get("prompt",{}).get("psReadLine",{}).get("colors",{}); nums["tok"]={}; nums["bgtok"]={}
    fgtok={k:v for k,v in tok.items() if k not in BG_TOKENS}
    for k,v in fgtok.items():
        need=3 if k in MUTED_TOKENS else 4.5
        r=cr(v,bg); nums["tok"][k]=r
        if r<need: fails.append(f"token {k} {r:.2f}<{need}")
    for k in BG_TOKENS:
        if k not in tok: fails.append(f"missing background token {k}"); continue
        sb=tok[k]; rec={"color":sb,"vs_bg":cr(sb,bg),"fg":cr(fg,sb)}
        if rec["vs_bg"]<1.3: fails.append(f"{k} bg vs terminal bg {rec['vs_bg']:.2f}<1.3")
        if rec["fg"]<4.5: fails.append(f"fg on {k} {rec['fg']:.2f}<4.5")
        mains={t:cr(v,sb) for t,v in fgtok.items() if t in MAIN_TOKENS}
        muted={t:cr(v,sb) for t,v in fgtok.items() if t in MUTED_TOKENS}
        rec["min_main"]=min(mains.items(),key=lambda kv:kv[1]) if mains else None
        rec["min_muted"]=min(muted.items(),key=lambda kv:kv[1]) if muted else None
        for t,r in mains.items():
            if r<4.5: fails.append(f"token {t} on {k} {r:.2f}<4.5")
        for t,r in muted.items():   # advisory only: not part of the agreed bars
            if r<3: WARN.append(f"{doc['metadata']['slug']}: muted {t} on {k} {r:.2f}<3")
        nums["bgtok"][k]=rec
    if "selectionBackground" in c:
        nums["sel"]=cr(fg,c["selectionBackground"])
        if nums["sel"]<4.5: fails.append(f"selection fg {nums['sel']:.2f}<4.5")
        nums["selvis"]=de(lab(c["selectionBackground"]),lab(bg))
        if nums["selvis"]<8: fails.append(f"selection barely visible dE {nums['selvis']:.1f}")
    nums["cursor"]=cr(c.get("cursorColor",fg),bg)
    if nums["cursor"]<3: fails.append(f"cursor {nums['cursor']:.2f}<3")
    # red vs green
    for pr in (("red","green"),("brightRed","brightGreen")):
        a,b=c[pr[0]],c[pr[1]]
        n=de(lab(a),lab(b)); d=de(sim(a,M_DEU),sim(b,M_DEU)); p=de(sim(a,M_PRO),sim(b,M_PRO))
        dL=abs(sim(a,M_DEU)[0]-sim(b,M_DEU)[0])
        nums[f"{pr[0]}/{pr[1]}"]=dict(dE=n,deutan_dE=d,protan_dE=p,deutan_dL=dL)
        if n<40: fails.append(f"{pr} normal dE {n:.1f}<40")
        if d<20: fails.append(f"{pr} deutan dE {d:.1f}<20")
        if p<15: fails.append(f"{pr} protan dE {p:.1f}<15")
    # bright vs normal distinct
    nums["bright_dE"]={}
    for h in HUES+["black","white"]:
        bh="bright"+h[0].upper()+h[1:]
        v=de(lab(c[h]),lab(c[bh])); nums["bright_dE"][h]=v
        if v<12: fails.append(f"{h}/{bh} dE {v:.1f}<12")
    # hue slots mutually distinct
    for i,a in enumerate(HUES):
        for b2 in HUES[i+1:]:
            v=de(lab(c[a]),lab(c[b2]))
            if v<20: fails.append(f"{a}~{b2} dE {v:.1f}<20")
    return fails, nums
if __name__=="__main__":
    allok=True; out={}
    paths=[pathlib.Path(a) for a in sys.argv[1:]] or list(DEFAULT)
    if not paths:
        print("no theme files to check", file=sys.stderr)
        sys.exit(1)
    for p in paths:
        doc=json.loads(p.read_text()); f,n=check(doc); out[doc["metadata"]["slug"]]=n
        mn=min(n["ansi"].items(),key=lambda kv:kv[1])
        sel=n.get("sel"); sel_txt=f"{sel:.2f}" if sel is not None else "n/a"
        tok_vals=list(n["tok"].values()); tok_txt=f"{min(tok_vals):.2f}" if tok_vals else "n/a"
        print(f"{doc['metadata']['slug']:12s} fg {n['fg']:.2f} minANSI {mn[1]:.2f}({mn[0]}) bBlack {n['brightBlack']:.2f} sel {sel_txt} minTok {tok_txt} RG-deut {n['red/green']['deutan_dE']:.1f} bRG-deut {n['brightRed/brightGreen']['deutan_dE']:.1f} minBright {min(n['bright_dE'].values()):.1f} "+" ".join(f"{k[:3]} {r['color']} bg{r['vs_bg']:.2f} fg{r['fg']:.2f} main{r['min_main'][1]:.2f}" for k,r in n['bgtok'].items())+f"  {'PASS' if not f else 'FAIL: '+'; '.join(f)}")
        allok&=not f
    for w in dict.fromkeys(WARN): print("  warn:",w)
    json.dump(out,open(METRICS,"w"),indent=1)
    sys.exit(0 if allok else 1)
