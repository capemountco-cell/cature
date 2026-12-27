"""Tone statistics of finished pictures, to compare sets:

  python3 -I finished_stats.py "name=glob" ["name=glob" ...]

Prints CIELab lightness percentiles, pure black and clipped shares, shadow entropy (bits),
flat-shadow noise and the colour of near-neutral areas for each set. Works on any rendered
JPEG/PNG/PPM; used to compare Silver against finished night pictures (see README)."""
import os, sys, glob, numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bench import lab, box3
def stats(path, edge=1024):
    im=Image.open(path).convert('RGB'); im.thumbnail((edge,edge)); a=np.asarray(im)
    L,A,B=lab(a)
    sh=L<np.percentile(L,30)
    h,_=np.histogram(L[sh],bins=2000,range=(0,100)); p=h[h>0]/h.sum()
    hp=L-box3(L); g=np.abs(box3(L)-box3(box3(L))); flat=sh&(g<np.percentile(g[sh],50))
    n=np.hypot(A,B)<12
    pc=np.percentile(L,[5,25,50,75,95])
    return dict(p5=pc[0],p25=pc[1],p50=pc[2],p75=pc[3],p95=pc[4],crushed=(L<2.5).mean()*100,clipped=(a>=254).any(-1).mean()*100,
                shadow_bits=-(p*np.log2(p)).sum(),shadow_noise=hp[flat].std(),cast=np.hypot(A[n].mean(),B[n].mean()) if n.any() else np.nan,
                cast_b=B[n].mean() if n.any() else np.nan)
sets={k:sorted(glob.glob(v)) for k,v in [a.split('=',1) for a in sys.argv[1:]]}
keys=['p5','p25','p50','p75','p95','crushed','clipped','shadow_bits','shadow_noise','cast','cast_b']
print('| set | n | '+' | '.join(keys)+' |'); print('|---|---|'+'---|'*len(keys))
for k,fs in sets.items():
    r=[stats(f) for f in fs]
    print(f'| {k} | {len(fs)} | '+' | '.join('%.2f'%np.nanmean([x[c] for x in r]) for c in keys)+' |')
