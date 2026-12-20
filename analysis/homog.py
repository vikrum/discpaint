# homog.py RIMFILE HOLEFILE rimAngles holeAngles -> homography G (disc mm -> image px), rows printed
import sys, math
def pts(fn, ok):
    P=[]
    for ln in open(fn):
        d,r,x,y=ln.split(); d=int(d)
        if ok(d): P.append((float(x),float(y)))
    return P
def solve(A,b):
    n=len(b); M=[row[:]+[b[i]] for i,row in enumerate(A)]
    for i in range(n):
        p=max(range(i,n),key=lambda k:abs(M[k][i])); M[i],M[p]=M[p],M[i]
        for k in range(n):
            if k!=i:
                f=M[k][i]/M[i][i]
                for j in range(i,n+1): M[k][j]-=f*M[i][j]
    return [M[i][n]/M[i][i] for i in range(n)]
def fitconic(P, s=1000.0):
    # a x^2 + b xy + c y^2 + d x + e y = 1 in scaled coords, then robust trim
    use=P[:]
    for it in range(4):
        A=[[0]*5 for _ in range(5)]; b=[0]*5
        for x,y in use:
            x/=s;y/=s; v=[x*x,x*y,y*y,x,y]
            for i in range(5):
                b[i]+=v[i]
                for j in range(5): A[i][j]+=v[i]*v[j]
        a,bb,c,d,e=solve(A,b)
        C=[[a/s/s,bb/2/s/s,d/2/s],[bb/2/s/s,c/s/s,e/2/s],[d/2/s,e/2/s,-1]]
        res=[abs(cval(C,x,y)) for x,y in P]
        srt=sorted(res); thr=3*srt[len(srt)//2]+1e-12
        use=[p for p,rr in zip(P,res) if rr<thr]
    return C,len(use),len(P)
def cval(C,x,y):
    v=[x,y,1]; return sum(v[i]*C[i][j]*v[j] for i in range(3) for j in range(3))
def det3(M):
    return (M[0][0]*(M[1][1]*M[2][2]-M[1][2]*M[2][1])-M[0][1]*(M[1][0]*M[2][2]-M[1][2]*M[2][0])+M[0][2]*(M[1][0]*M[2][1]-M[1][1]*M[2][0]))
def ell_center(C):
    a,b,c=C[0][0],C[0][1],C[1][1]; d,e=C[0][2],C[1][2]
    D=a*c-b*b; return ((b*e-c*d)/D,(b*d-a*e)/D)
def rng(s):
    out=set()
    for part in s.split(','):
        lo,hi=map(int,part.split('-')); out|=set(range(lo,hi+1))
    return lambda d: d in out
Crim,nu,nt=fitconic(pts(sys.argv[1],rng(sys.argv[3])))
Chole,nu2,nt2=fitconic(pts(sys.argv[2],rng(sys.argv[4])),s=200.0)
print("rim disc",Crim[0][0]*Crim[1][1]-Crim[0][1]**2,"hole disc",0)
print("rim used",nu,"/",nt,"center",ell_center(Crim)," hole used",nu2,"/",nt2,"center",ell_center(Chole))
# generalized eigen: det(Crim - l Chole)=0
f=lambda l: det3([[Crim[i][j]-l*Chole[i][j] for j in range(3)] for i in range(3)])
# scan for sign changes on log grid both signs
roots=[]
grid=[s*10**(k/50) for s in (-1,1) for k in range(-600,600)]
grid.sort()
for a,b in zip(grid,grid[1:]):
    fa,fb=f(a),f(b)
    if fa==0: roots.append(a)
    elif fa*fb<0:
        for _ in range(200):
            m=(a+b)/2
            if f(a)*f(m)<=0: b=m
            else: a=m
        roots.append((a+b)/2)
cands=[]
for l in roots:
    M=[[Crim[i][j]-l*Chole[i][j] for j in range(3)] for i in range(3)]
    r0,r1=M[0],M[1]
    v=[r0[1]*r1[2]-r0[2]*r1[1], r0[2]*r1[0]-r0[0]*r1[2], r0[0]*r1[1]-r0[1]*r1[0]]
    if abs(v[2])>1e-30:
        x,y=v[0]/v[2],v[1]/v[2]
        inside = cval(Crim,x,y)<0 and cval(Chole,x,y)<0
        cands.append((inside,l,x,y))
print("eig cands",cands)
hc=ell_center(Chole); c=min(cands,key=lambda t:(t[2]-hc[0])**2+(t[3]-hc[1])**2); cx,cy=c[2],c[3]
print('chosen center',cx,cy)
# line at infinity image: polar of c wrt rim
lv=[sum(Crim[i][j]*[cx,cy,1][j] for j in range(3)) for i in range(3)]
# H1 maps image -> affine frame: rows [1,0,0],[0,1,0],[l1/l3,l2/l3,1]; choose sign so center maps with w>0
H1=[[1,0,0],[0,1,0],[lv[0]/lv[2],lv[1]/lv[2],1]]
w=H1[2][0]*cx+H1[2][1]*cy+1
print("w at center",w)
def inv3(M):
    d=det3(M)
    return [[(M[(j+1)%3][(i+1)%3]*M[(j+2)%3][(i+2)%3]-M[(j+1)%3][(i+2)%3]*M[(j+2)%3][(i+1)%3])/d for j in range(3)] for i in range(3)]
def mul(A,B): return [[sum(A[i][k]*B[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
def T(A): return [[A[j][i] for j in range(3)] for i in range(3)]
Hi=inv3(H1)
Ca=mul(T(Hi),mul(Crim,Hi))   # rim in affine frame
ux,uy=ell_center(Ca)
# shape: (x-u)^T M (x-u) = k
a,b,cc=Ca[0][0],Ca[0][1],Ca[1][1]
k=-cval(Ca,ux,uy)
M=[[a/k,b/k],[b/k,cc/k]]
# sqrtm of 2x2 SPD
tr=M[0][0]+M[1][1]; dt=M[0][0]*M[1][1]-M[0][1]**2; s=math.sqrt(dt); t=math.sqrt(tr+2*s)
S=[[(M[0][0]+s)/t,M[0][1]/t],[M[0][1]/t,(M[1][1]+s)/t]]
R=60.0
A=[[R*S[0][0],R*S[0][1]],[R*S[1][0],R*S[1][1]]]  # affine-frame -> mm
# full image->mm: mm = A (H1 x / w - u)
F=[[A[0][0],A[0][1],-(A[0][0]*ux+A[0][1]*uy)],[A[1][0],A[1][1],-(A[1][0]*ux+A[1][1]*uy)],[0,0,1]]
Gi=mul(F,H1)          # image -> mm (homog)
G=inv3(Gi)            # mm -> image
n=G[2][2]; G=[[v/n for v in row] for row in G]
print("det A",A[0][0]*A[1][1]-A[0][1]*A[1][0])
print("G", " ".join(f"{v:.10g}" for row in G for v in row))
def toimg(x,y):
    X=G[0][0]*x+G[0][1]*y+G[0][2]; Y=G[1][0]*x+G[1][1]*y+G[1][2]; W=G[2][0]*x+G[2][1]*y+G[2][2]; return X/W,Y/W
def tomm(px,py):
    X=Gi[0][0]*px+Gi[0][1]*py+Gi[0][2]; Y=Gi[1][0]*px+Gi[1][1]*py+Gi[1][2]; W=Gi[2][0]*px+Gi[2][1]*py+Gi[2][2]; return X/W,Y/W
print("center img",toimg(0,0))
hr=[math.hypot(*tomm(x,y)) for x,y in pts(sys.argv[2],rng(sys.argv[4]))]
rr=[math.hypot(*tomm(x,y)) for x,y in pts(sys.argv[1],rng(sys.argv[3]))]
print("hole radius mm: mean %.3f min %.3f max %.3f"%(sum(hr)/len(hr),min(hr),max(hr)))
print("rim radius mm: mean %.3f min %.3f max %.3f"%(sum(rr)/len(rr),min(rr),max(rr)))
