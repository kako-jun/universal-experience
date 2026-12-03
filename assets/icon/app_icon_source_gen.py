import random, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
N=1024; random.seed(5)
pal=[(220,50,47),(46,160,80),(240,140,30),(40,110,200),(245,205,40),(30,170,170),(220,50,47),(46,160,80)]
WHITE=(255,255,255)
# 丸を散らす範囲: 端から約13%内側（中心の円形に近い領域）
cx0=cy0=512; RMAX=410
dots=[]
tries=0
while len(dots)<80 and tries<20000:
    tries+=1
    r=random.randrange(30,58); a=random.random()*2*math.pi; rr=(RMAX-r)*math.sqrt(random.random()); x=cx0+rr*math.cos(a); y=cy0+rr*math.sin(a)
    if all((x-a2)**2+(y-b2)**2>(r+s+10)**2 for a2,b2,s in dots): dots.append((x,y,r))
def draw(img):
    d=ImageDraw.Draw(img)
    for i,(x,y,r) in enumerate(dots):
        c=pal[i%len(pal)]; j=random.Random(i).randint(-12,12); c=tuple(max(0,min(255,v+j)) for v in c); d.ellipse((x-r,y-r,x+r,y+r),fill=c)
    return img
base=draw(Image.new('RGB',(N,N),WHITE))
M=np.array([[0.367322,0.860646,-0.227968],[0.280085,0.672501,0.047413],[-0.011820,0.042940,0.968881]])
def cvd(im):
    a=np.array(im).astype(float)/255; a=a@M.T; return Image.fromarray((np.clip(a,0,1)*255).astype('uint8'))
inner=cvd(base.filter(ImageFilter.GaussianBlur(12)))
out=base.copy()
cx,cy,R=420,420,250
lm=Image.new('L',(N,N),0); ImageDraw.Draw(lm).ellipse((cx-R,cy-R,cx+R,cy+R),fill=255)
out.paste(inner,(0,0),lm.filter(ImageFilter.GaussianBlur(1)))
dd=ImageDraw.Draw(out); INK=(20,28,32); WH=(255,255,255); OUT=18
ang=math.radians(45); ux,uy=math.cos(ang),math.sin(ang); nx,ny=-uy,ux
h0=(cx+R*ux,cy+R*uy); h1=(cx+(R+256)*ux,cy+(R+256)*uy)
def handle(w,fill):
    # lens-side end is FLAT (hidden inside the ring band); only the far end is round
    e=(h1[0]-ux*w/2,h1[1]-uy*w/2)
    pts=[(h0[0]+nx*w/2,h0[1]+ny*w/2),(e[0]+nx*w/2,e[1]+ny*w/2),(e[0]-nx*w/2,e[1]-ny*w/2),(h0[0]-nx*w/2,h0[1]-ny*w/2)]
    dd.polygon(pts,fill=fill); dd.ellipse((e[0]-w/2,e[1]-w/2,e[0]+w/2,e[1]+w/2),fill=fill)
handle(92+2*OUT,WH)
dd.ellipse((cx-R-24-OUT,cy-R-24-OUT,cx+R+24+OUT,cy+R+24+OUT),outline=WH,width=48+2*OUT)
handle(92,INK)
dd.ellipse((cx-R-24,cy-R-24,cx+R+24,cy+R+24),outline=INK,width=48)
out.save('app_icon_source.png')
