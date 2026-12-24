import re
MARKS=("#","//","/*","--","<!--","%",";")
WORDS=("...","…","rest of","resto del","existing code","codice esistente","unchanged","invariat","as before","come prima","same as","altro codice","other code","il tuo codice","your code")
def blank(l): return not l.strip()
def ind(l): return len(l)-len(l.lstrip(" \t"))
def elision(l,F):
    t=l.strip().lower()
    if t in("...","…"): return l not in F
    return t.startswith(MARKS) and any(w in t for w in WORDS) and l.strip() not in [x.strip() for x in F]
def trim(L):
    a,b=0,len(L)
    while a<b and blank(L[a]): a+=1
    while b>a and blank(L[b-1]): b-=1
    return L[a:b]
def trim_end(L):
    b=len(L)
    while b>0 and blank(L[b-1]): b-=1
    return L[:b]
def shift(L,to):
    m=min([ind(l) for l in L if not blank(l)] or [0])
    return ["" if blank(l) else to+l[m:] for l in L]
D=re.compile(r"^(\s*)(?:async\s+)?(?:def|class)\s+([A-Za-z_]\w*)")
def defs(L):
    out=[]
    for i,l in enumerate(L):
        m=D.match(l)
        if not m: continue
        k=ind(l); s=i
        while s>0 and L[s-1].strip().startswith("@") and ind(L[s-1])==k: s-=1
        # the signature can take more lines
        j=i; depth=0
        while j<len(L):
            depth+=sum(L[j].count(c) for c in "([{")-sum(L[j].count(c) for c in ")]}")
            j+=1
            if depth<=0: break
        e=j
        while j<len(L):
            if not blank(L[j]):
                if ind(L[j])<=k and not (L[j].strip().startswith("#") and False): break
                e=j+1
            j+=1
        out.append((m.group(2),s,e,k))
    return out
def lcs(a,b):
    p=[0]*(len(b)+1)
    for x in a:
        q=[0]
        for j,y in enumerate(b): q.append(p[j]+1 if x==y else max(p[j+1],q[j]))
        p=q
    return p[-1]
def like(a,b):
    a,b=a.strip(),b.strip()
    if a==b: return True
    if len(a)<4 or len(b)<4 or len(a)>300 or len(b)>300: return False
    return 2*lcs(a,b)>=0.7*(len(a)+len(b))
def merge_class(R,h,C,c):
    """methods of the class of C into the class of R, one by one"""
    k=min([d[3] for d in defs(C[c[1]:c[2]]) if d[3]>c[3]] or [None]) if any(d[3]>c[3] for d in defs(C[c[1]:c[2]])) else None
    if k is None: return None
    part=C[c[1]:c[2]]; names=[]
    for d in [d for d in defs(part) if d[3]==k]:
        r=put_method(R,h[0],part[d[1]:d[2]],d[0])
        if not r: return None
        R=r; names.append(d[0])
    return R,names
def put_method(R,cls,body,name):
    h=[d for d in defs(R) if d[0]==cls]
    if len(h)!=1: return None
    h=h[0]; ch=[d for d in defs(R) if h[1]<d[1] and d[2]<=h[2] and d[3]>h[3]]
    k=min([d[3] for d in ch] or [h[3]+4]); hit=[d for d in ch if d[0]==name and d[3]==k]
    b=shift(body," "*k)
    if len(hit)==1: return R[:hit[0][1]]+b+R[hit[0][2]:]
    if hit: return None
    return R[:h[2]]+[""]+b+R[h[2]:]
def imp(l): return l.startswith("import ") or l.startswith("from ")
def add_imports(F,C):
    have={x.strip() for x in F}
    new=[l for l in C if imp(l) and l.strip() not in have]
    if not new: return F
    at=max([i+1 for i,l in enumerate(F) if imp(l)] or [0])
    if at==0:
        while at<len(F) and F[at].startswith("#"): at+=1
    return F[:at]+new+F[at:]
def place(F,C,py,inside=None):
    C=trim(C); nF=[l.strip() for l in F if not blank(l)]; nC=[l.strip() for l in C if not blank(l)]
    if not nC: return None
    if not nF: return C,"new"
    same=lcs(nF,nC)
    if py:
        dF=defs(F); dC=defs(C); names={d[0] for d in dC}
        top=[d for d in dF if d[3]==0]
        missing=[d for d in top if d[0] not in names]
        # only functions, while the file has other code too: it isn't the whole file
        loose=lambda L,dd:[l for i,l in enumerate(L) if not blank(l) and not imp(l) and not l.strip().startswith("#") and not any(d[1]<=i<d[2] for d in dd)]
        if dC and not missing and not loose(C,dC) and loose(F,dF): missing=[1]
    else: missing=[]
    if same>=0.6*len(nF) and not missing: return C,"whole"
    if py and dC:
        k=min(d[3] for d in dC); tops=[d for d in dC if d[3]==k]
        R=list(F); done=[]; fresh=[]
        for c in tops:
            n,s,e,_=c
            only=sum(1 for l in C[s:e] if not blank(l))==1      # just its header: a place, not code
            hits=[d for d in defs(R) if d[0]==n]
            if k>0 and inside: hits=[]
            if len(hits)>1: return None
            if hits:
                h=hits[0]
                if only: continue
                if C[s:e][0].strip().startswith("class") or any(l.strip().startswith("class "+n) for l in C[s:e][:3]):
                    mine={d[0] for d in defs(C[s:e])}
                    if any(d[0] not in mine for d in defs(R[h[1]:h[2]])):
                        r=merge_class(R,h,C,c)
                        if not r: return None
                        R=r[0]; done+=[n+"."+x for x in r[1]]; continue
                R[h[1]:h[2]]=shift(C[s:e]," "*h[3]); done.append(n)
            elif k>0 and inside:
                r=put_method(R,inside,C[s:e],n)
                if not r: return None
                R=r; done.append(inside+"."+n)
            elif only: return None
            else: fresh.append((n,C[s:e]))
        if fresh:
            t=[d for d in defs(R) if d[3]==0]
            at=t[-1][2] if t else max([i+1 for i,l in enumerate(R) if imp(l)] or [0])
            for n,b in fresh:
                x=(["",""] if at>0 else [])+shift(b,"")+["",""]
                rest=at
                while rest<len(R) and blank(R[rest]): rest+=1
                R=R[:at]+(x if rest<len(R) else x[:-2])+R[rest:]; at+=len(x)-2; done.append(n)
        return (add_imports(R,C),"functions "+", ".join(done)) if done else (F,"")
    # the lines that are in both only once, in order
    from collections import Counter
    cF=Counter(l.strip() for l in F); cC=Counter(l.strip() for l in C)
    pos={l.strip():i for i,l in enumerate(F)}
    an=[(j,pos[l.strip()]) for j,l in enumerate(C) if sum(ch.isalnum() for ch in l)>=2 and cF[l.strip()]==1 and cC[l.strip()]==1]
    best=[]; # longest increasing
    B=[1]*len(an);P=[-1]*len(an)
    for x in range(len(an)):
        for y in range(x):
            if an[y][1]<an[x][1] and B[y]+1>B[x]: B[x]=B[y]+1;P[x]=y
    if not an:
        # a very short file, all rewritten
        n=sum(1 for l in nF if any(like(l,c) for c in nC))
        return (C,"whole") if len(nF)<=10 and n>=0.5*len(nF) and like(nF[0],nC[0]) or len(nF)<=3 and n>=0.5*len(nF) else None
    x=max(range(len(an)),key=lambda i:B[i])
    while x>=0: best.insert(0,an[x]); x=P[x]
    a,b=best[0][1],best[-1][1]; met=len(best)
    for (j0,f0),(j1,f1) in zip(best,best[1:]):
        mid=[l for l in F[f0+1:f1] if not blank(l)]
        met+=sum(1 for l in mid if any(like(l,c) for c in C[j0+1:j1]))
    # lines next to them that only changed a little, or that are not unique ("}", "return x")
    for l in C[best[-1][0]+1:]:
        if blank(l): continue
        j=b+1
        while j<len(F) and blank(F[j]): j+=1
        if j<len(F) and like(l,F[j]): b=j; met+=1
    for l in reversed(C[:best[0][0]]):
        if blank(l): continue
        j=a-1
        while j>=0 and blank(F[j]): j-=1
        if j>=0 and like(l,F[j]): a=j; met+=1
    size=sum(1 for l in F[a:b+1] if not blank(l))
    if met<0.5*size or met<0.25*len(nC): return None
    # imports of the snippet far above the rest
    m=ind(F[best[0][1]])-ind(C[best[0][0]])
    body=shift(C," "*max(0,min(ind(l) for l in C if not blank(l))+m))
    return F[:a]+body+F[b+1:],f"lines {a+1}-{b+1}"
def propose(file,code,py=True,sel=None):
    F=file.split("\n"); tail=F and F[-1]==""
    if tail: F=F[:-1]
    C=code.split("\n")
    if sel and sel.strip() and file.count(sel.strip("\n"))==1 and not any(elision(l,F) for l in C):
        s=sel.strip("\n"); i=file.index(s); first=s.split("\n")[0]
        ls=file.rfind("\n",0,i)+1
        if not file[ls:i].strip():
            k=re.match(r"\s*",file[ls:].split("\n")[0]).group(0)
            new="\n".join(shift(trim(C),k)); return file[:ls]+new+file[i+len(s):],"selection"
    segs=[[]]; opened=[False]
    for l in C:
        if elision(l,F):
            # left out inside a function: what came before is only its beginning, not the whole function
            d=defs(segs[-1]) if py else []
            opened[-1]=any(x[2]==len(trim_end(segs[-1])) and x[3]<ind(l) for x in d)
            segs.append([]); opened.append(False)
        else: segs[-1].append(l)
    opened=[o for s,o in zip(segs,opened) if trim(s)]
    segs=[s for s in segs if trim(s)]
    if not segs: return None
    how=[]; inside=None; cut=len(segs)>1 or any(elision(l,F) for l in C)
    for s,o in zip(segs,opened):
        r=place_part(F,s,py and not o,inside) if cut else place(F,s,py)
        if not r: return None
        F,h=r
        if h: how.append(h)
        for l in s:
            if py and re.match(r"class\s+(\w+)",l): inside=re.match(r"class\s+(\w+)",l).group(1)
            elif py and l.strip() and ind(l)==0: inside=None
    out="\n".join(F)+("\n" if tail or how==["whole"] else "")
    return (out,"; ".join(how)) if out!=file else None
def place_part(F,s,py,inside=None):
    r=place(F,s,py,inside)
    if r and r[1]=="whole": # a part never replaces the whole file
        return None
    return r
