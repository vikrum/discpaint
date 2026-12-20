import math
L=133.33333333333334e-6; r0n=24.0; pn=0.739819e-3
trackLen=math.pi*(58.0**2-24.0**2)/pn
def p_from(r0,r1): return math.pi*(r1*r1-r0*r0)/trackLen
def theta(r,r0,p,r0t,pt):
    k=math.pi*(r*r-r0t*r0t)/(pt*L)
    return 2*math.pi*(math.sqrt(r0*r0+p*L*k/math.pi)-r0)/p
def tau_vs(r,r0,p,r0t,pt,h=1e-3):
    d=lambda rr: 2*math.pi*(rr-r0t)/pt - theta(rr,r0,p,r0t,pt)
    return (d(r+h)-d(r-h))/(2*h)
A=(23.9175,p_from(23.9175,57.9201)); C=(23.91657,p_from(23.91657,57.91823))
disc1=[(27.5,0.2645),(32.5,0.321),(37.5,0.360),(42.5,0.4273),(47.5,0.467),(52.5,0.548)]
disc2=[(37.5,0.305),(47.5,0.284)]
disc3=[(r,0.138-232/(r*r)) for r in (27,31,36,41,46,51,55)]   # traced residual vs C (photo = fit convention)
def cost(r0t,pt):
    c=sum(((tau_vs(r,r0n,pn,r0t,pt)-2*math.pi/P)/0.5)**2 for r,P in disc1)
    c+=sum(((tau_vs(r,*A,r0t,pt)-v)/0.06)**2 for r,v in disc2)
    c+=sum(((tau_vs(r,*C,r0t,pt)-v)/0.03)**2 for r,v in disc3)
    return c
r0t,pt=C; c=cost(r0t,pt); s1,s2=0.01,1e-4
while s1>1e-8:
    imp=False
    for a,b in ((s1,0),(-s1,0),(0,s2),(0,-s2),(s1,s2),(-s1,-s2),(s1,-s2),(-s1,s2)):
        cc=cost(r0t+a,pt*(1+b))
        if cc<c: c,r0t,pt=cc,r0t+a,pt*(1+b); imp=True
    if not imp: s1/=2; s2/=2
r1t=math.sqrt(r0t**2+pt*trackLen/math.pi)
print(f"new: r0={r0t:.5f} r1={r1t:.5f} pitch={pt*1e3:.6f} µm chi2={c:.2f}")
print(" disc3 resid vs C (meas/pred):","  ".join(f"{r}:{v:+.3f}/{tau_vs(r,*C,r0t,pt):+.3f}" for r,v in disc3))
print(" disc2 resid vs A (meas/pred):","  ".join(f"{r}:{v:+.3f}/{tau_vs(r,*A,r0t,pt):+.3f}" for r,v in disc2))
print(" disc1 (meas/pred):","  ".join(f"{r}:{2*math.pi/P:.1f}/{tau_vs(r,r0n,pn,r0t,pt):.1f}" for r,P in disc1))
# predicted total swirl across 24.5-57.5 after correcting, if disc3 trace is off by ±0.02 rad/mm
