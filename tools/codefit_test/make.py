# writes cases.json: the hand-made cases and pieces of real files, with what fit.py answers
import json,random,ast,glob
from fit import propose
from cases import CASES
random.seed(7); out=[]
def add(n,f,c,py=True,sel=None):
    r=propose(f,c,py=py,sel=sel)
    out.append({"name":n,"file":f,"code":c,"python":py,"selection":sel,"text":r and r[0],"place":r and r[1]})
for c in CASES: add(*c)
for f in sorted(g for g in glob.glob("/usr/lib/python3*/*.py") if 800<len(open(g,errors="ignore").read())<12000)[:90]:
    s=open(f).read()
    try: t=ast.parse(s)
    except Exception: continue
    L=s.split("\n")
    for n in [n for n in ast.walk(t) if isinstance(n,(ast.FunctionDef,ast.ClassDef))][:6]:
        k=n.col_offset; p=[l[k:] for l in L[n.lineno-1:n.end_lineno]]
        j=random.randrange(len(p)); q=p[:j]+["    zz = 1"]+p[j+1:]
        add(f+":"+n.name,s,"\n".join(q)); add(f+":cut",s,"\n".join(p[:2]+["    # ... existing code"]+p[-2:]))
    for _ in range(3):
        i=random.randrange(max(1,len(L)-9)); w=L[i:i+8]; add(f+":lines",s,"\n".join(w[:4]+["zz = 1"]+w[5:]),False)
json.dump(out,open("cases.json","w")); print(len(out),"cases")
