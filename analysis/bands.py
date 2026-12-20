def load(f):
    r=[];v=[]
    for line in open(f):
        a,b=line.split()
        if b!='nan': r.append(int(a)); v.append(float(b))
    return r,v
def smooth(v,w):
    h=w//2; return [sum(v[max(0,i-h):i+h+1])/len(v[max(0,i-h):i+h+1]) for i in range(len(v))]
def period(seg):
    m=sum(seg)/len(seg); seg=[x-m for x in seg]; e=sum(x*x for x in seg) or 1
    ac=[sum(seg[i]*seg[i+l] for i in range(len(seg)-l))/e for l in range(0,40)]
    # first peak after first zero crossing
    z=next((l for l in range(1,40) if ac[l]<0),None)
    if z is None: return None,0
    l=max(range(z,40),key=lambda l:ac[l])
    # parabolic refine
    if 0<l<39:
        a,b,c=ac[l-1],ac[l],ac[l+1]; den=a-2*b+c
        off=0.5*(a-c)/den if den else 0
    else: off=0
    return l+off, ac[l]
import sys
rows=[]
for A in range(40,90,5):
    r,v=load(f'prof-{A}.txt')
    s=smooth(v,7); base=smooth(v,61); d=[a-b for a,b in zip(s,base)]
    # find bright ring peaks
    pk=[]
    for i in range(41,len(d)-41):
        if d[i]>8 and d[i]==max(d[i-40:i+41]): pk.append(r[i])
    # keep peaks forming ~5mm spacing chain (150-200px)
    chain=[]
    for p in pk:
        if not chain or 150<=p-chain[-1]<=205: chain.append(p)
        elif p-chain[-1]>205: chain=[p] if len(chain)<3 else chain
    out=f"{A:3d}° rings {chain}"
    hp=[a-b for a,b in zip(v,smooth(v,21))]
    for a,b in zip(chain,chain[1:]):
        i0=r.index(a)+18; i1=r.index(b)-18
        per,q=period(hp[i0:i1])
        if per: 
            mm=5.0*per/(b-a); rows.append((A,a,b,mm,q))
            out+=f" | {(b-a)/5:.1f}px/mm P={mm:.3f}mm q={q:.2f}"
    print(out)
