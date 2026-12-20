import math
L=133.33333333333334e-6            # mm, app channel bit length
r0n=24.0; pn=0.739819e-3           # app DVD model (pitch solved from 24→58)
meas=[(27.5,[0.262,0.267]),(32.5,[0.309,0.333]),(37.5,[0.360,0.364,0.356]),(42.5,[0.456,0.413,0.413]),(47.5,[0.449,0.450,0.502]),(52.5,[0.548])]
pts=[(r,2*math.pi/(sum(v)/len(v)),len(v)) for r,v in meas]
def dtheta(r,r0t,pt):
    k=math.pi*(r*r-r0t*r0t)/(pt*L)
    return 2*math.pi*(r-r0t)/pt - 2*math.pi*(math.sqrt(r0n*r0n+pn*L*k/math.pi)-r0n)/pn
def tau(r,r0t,pt,h=1e-3): return (dtheta(r+h,r0t,pt)-dtheta(r-h,r0t,pt))/(2*h)
def cost(r0t,pt,sgn): return sum(w*(sgn*tau(r,r0t,pt)-t)**2 for r,t,w in pts)
for sgn in (+1,-1):
    best=None
    for dr in [x*0.002 for x in range(-150,151)]:
        for dp in [x*0.05e-3 for x in range(-80,81)]:   # relative pitch change
            r0t=r0n+dr; pt=pn*(1+dp); c=cost(r0t,pt,sgn)
            if best is None or c<best[0]: best=(c,r0t,pt)
    c,r0t,pt=best
    # refine
    s1,s2=0.001,0.02e-3
    for _ in range(60):
        imp=False
        for a,b in ((s1,0),(-s1,0),(0,s2),(0,-s2)):
            cc=cost(r0t+a,pt*(1+b),sgn)
            if cc<c: c,r0t,pt=cc,r0t+a,pt*(1+b); imp=True
        if not imp: s1/=2; s2/=2
    trackLen=math.pi*(58.0**2-24.0**2)/pn
    r1=math.sqrt(r0t**2+pt*trackLen/math.pi)
    print(f"sign {sgn:+d}: r0={r0t:.4f} mm  pitch={pt*1e3:.5f} µm ({(pt/pn-1)*1e3:+.3f}‰)  -> app r1={r1:.4f} mm  rms={math.sqrt(c/sum(w for *_,w in pts)):.2f} rad/mm")
    print("   ", "  ".join(f"{r}:{t:.1f}/{sgn*tau(r,r0t,pt):.1f}" for r,t,_ in pts))
