# Disc 4 (squares-10mm-cal2.iso, photo IMG_9010, perspective-rectified): residual twist vs the cal2 geometry.
import math
L=133.33333333333334e-6; trackLen=math.pi*(58.0**2-24.0**2)/0.739819e-3
def p_from(r0,r1): return math.pi*(r1*r1-r0*r0)/trackLen
def theta(r,r0,p,r0t,pt):
    k=math.pi*(r*r-r0t*r0t)/(pt*L); return 2*math.pi*(math.sqrt(r0*r0+p*L*k/math.pi)-r0)/p
def tau_vs(r,r0,p,r0t,pt,h=1e-3):
    d=lambda rr: 2*math.pi*(rr-r0t)/pt - theta(rr,r0,p,r0t,pt)
    return (d(r+h)-d(r-h))/(2*h)
C2=(23.91731,p_from(23.91731,57.91778)); C=(23.91657,p_from(23.91657,57.91823)); A=(23.9175,p_from(23.9175,57.9201))
disc4=[(26,-0.0062),(28,-0.0004),(30,0.0057),(32,0.0078),(34,0.0114),(36,0.0167),(38,0.0198),(40,0.0223),
       (42,0.0231),(44,0.0237),(48,0.0269),(50,0.0278),(52,0.0291),(54,0.0301),(56,0.0311)]
disc3=[(r,0.138-232/(r*r)) for r in (27,31,36,41,46,51,55)]
disc2=[(37.5,0.305),(47.5,0.284)]
def cost(r0t,pt): return sum(((tau_vs(r,*C2,r0t,pt)-v)/0.002)**2 for r,v in disc4)
r0t,pt=C2; c=cost(r0t,pt); s1,s2=0.001,1e-5
while s1>1e-9:
    imp=False
    for a,b in ((s1,0),(-s1,0),(0,s2),(0,-s2),(s1,s2),(-s1,-s2),(s1,-s2),(-s1,s2)):
        cc=cost(r0t+a,pt*(1+b))
        if cc<c: c,r0t,pt=cc,r0t+a,pt*(1+b); imp=True
    if not imp: s1/=2; s2/=2
r1t=math.sqrt(r0t**2+pt*trackLen/math.pi)
print(f"disc4 fit: r0={r0t:.6f} r1={r1t:.6f} pitch={pt*1e3:.7f} um chi2={c:.2f} (n={len(disc4)})")
print(" disc4 meas/pred:","  ".join(f"{r}:{v:+.4f}/{tau_vs(r,*C2,r0t,pt):+.4f}" for r,v in disc4))
print(" disc3 meas/pred:","  ".join(f"{r}:{v:+.3f}/{tau_vs(r,*C,r0t,pt):+.3f}" for r,v in disc3))
print(" disc2 meas/pred:","  ".join(f"{r}:{v:+.3f}/{tau_vs(r,*A,r0t,pt):+.3f}" for r,v in disc2))
