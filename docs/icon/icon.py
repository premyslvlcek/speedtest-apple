# Lopecast app icon: the mesh gauge (option C3), in the Silverden mesh style.
#
# python3 icon.py writes final-{light,dark,tinted,mac}.svg. To render them (WebKit, so the gradient survives):
#   for f in light dark tinted mac; do qlmanage -t -s 1024 -o . final-$f.svg; done
# then mask the Mac corners and resize into SpeedTest/Assets.xcassets/AppIcon.appiconset (see docs/icon/README.md).
import math,sys
STOPS=[('0','#00f0fc'),('0.5','#1673e4'),('1','#a035f8')]
def pt(cx,cy,r,a): return (cx+r*math.cos(math.radians(a)),cy-r*math.sin(math.radians(a)))
def mark(mono=None):
    # mono: a single colour for the tinted variant
    cx,cy=512,560; n=10; a0,a1=215,-35; NA=48
    tN=(a0-NA)/(a0-a1)
    def th(t):  # thickness rises to a peak at the needle, then eases a little
        if t<=tN: return 46+124*(0.5-0.5*math.cos(math.pi*t/tN))
        return 170-40*((t-tN)/(1-tN))**2
    o=[];i_=[]
    for i in range(n):
        t=i/(n-1); a=a0+(a1-a0)*t; o.append(pt(cx,cy,380,a)); i_.append(pt(cx,cy,380-th(t),a))
    L=[]
    for i in range(n):
        L.append((o[i],i_[i]))
        if i<n-1: L+=[(o[i],o[i+1]),(i_[i],i_[i+1]),(o[i],i_[i+1])]
    D=[(p,14+6*th(i/(n-1))/170) for i,p in enumerate(o)]+[(p,14+6*th(i/(n-1))/170) for i,p in enumerate(i_)]
    hub=(cx,cy); L2=[]; length=232; w=44
    tip=pt(*hub,length,NA); l=pt(*hub,w,NA+90); r=pt(*hub,w,NA-90); back=pt(*hub,w*0.9,NA+180)
    L2=[(l,tip),(r,tip),(l,back),(r,back),(hub,tip)]
    D+=[(hub,26),(l,15),(r,15),(back,14)]
    e=pt(*hub,length*0.56,NA); d=36
    eye=[pt(*e,d,NA),pt(*e,d*0.62,NA+90),pt(*e,d,NA+180),pt(*e,d*0.62,NA-90)]
    # centre the whole mark: bounding box of every point
    pts=[p for ab in L+L2 for p in ab]+[tip]
    minx=min(p[0] for p in pts)-30;maxx=max(p[0] for p in pts)+30;miny=min(p[1] for p in pts)-30;maxy=max(p[1] for p in pts)+30
    dx=512-(minx+maxx)/2; dy=512-(miny+maxy)/2
    paint='url(#g)' if mono is None else mono; accent='#00f0fc' if mono is None else mono
    s=['<g transform="translate(%.1f %.1f)">'%(dx,dy),'<g stroke="%s" stroke-linecap="round">'%paint]
    s+=['<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke-width="15"/>'%(*a,*b) for a,b in L]
    s+=['<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke-width="16"/>'%(*a,*b) for a,b in L2]
    s.append('</g><g fill="%s">'%paint); s+=['<circle cx="%.1f" cy="%.1f" r="%.1f"/>'%(*p,rr) for p,rr in D]
    s.append('</g><circle cx="%.1f" cy="%.1f" r="32" fill="%s"/>'%(*tip,accent))
    s.append('<polygon fill="%s" points="%s"/></g>'%(('#000000' if mono else accent),' '.join('%.1f,%.1f'%p for p in eye)))
    return '\n'.join(s), (dx,dy)
def doc(inner,bg):
    g='<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="860" y1="220" x2="170" y2="800">'+''.join('<stop offset="%s" stop-color="%s"/>'%s for s in STOPS)+'</linearGradient></defs>'
    return '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'+g+(bg or '')+inner+'</svg>'
m,_=mark()
open('final-light.svg','w').write(doc(m,'<rect width="1024" height="1024" fill="#010310"/>'))
open('final-dark.svg','w').write(doc(m,'<rect width="1024" height="1024" fill="#000000"/>'))
t,_=mark(mono='#ffffff')
open('final-tinted.svg','w').write(doc(t,'<rect width="1024" height="1024" fill="#000000"/>'))
# Mac: the mark inside a 824 px rounded square with 100 px margins, transparent outside
mm,_=mark()
open('final-mac.svg','w').write(doc('<rect x="100" y="100" width="824" height="824" rx="185" fill="#010310"/><rect x="100.5" y="100.5" width="823" height="823" rx="185" fill="none" stroke="#1c2540" stroke-width="1"/><g transform="translate(512 512) scale(0.80) translate(-512 -512)">'+mm+'</g>',None))
