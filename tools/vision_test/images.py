# Three pictures whose right answers are known: code with an error, a chart, a sketch of a page
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle
code='''def media(voti):
    totale = 0
    for v in voti:
        totale += v
    return totale / len(voto)

print(media([7, 8, 9]))

Traceback (most recent call last):
  File "voti.py", line 7, in <module>
  File "voti.py", line 5, in media
NameError: name 'voto' is not defined'''
f=plt.figure(figsize=(9,5),facecolor="#1e1e1e"); f.text(.04,.93,code,family="monospace",size=15,color="#d4d4d4",va="top"); f.savefig("codice.png",dpi=130,facecolor="#1e1e1e"); plt.close(f)
f,a=plt.subplots(figsize=(8,5)); a.bar(["Gen","Feb","Mar","Apr","Mag"],[12,30,18,45,27]); a.set_title("Vendite per mese"); a.set_ylabel("Pezzi"); f.savefig("grafico.png",dpi=130); plt.close(f)
with plt.xkcd():
    f,a=plt.subplots(figsize=(6,7)); a.set_xlim(0,10); a.set_ylim(0,12); a.axis("off")
    for x,y,w,h,t in [(1,9.5,8,1.5,"Accedi"),(1,6.8,8,1.4,"Email"),(1,4.6,8,1.4,"Password"),(3,2,4,1.4,"Entra")]:
        a.add_patch(Rectangle((x,y),w,h,fill=False,lw=2)); a.text(x+w/2,y+h/2,t,ha="center",va="center",size=20)
    f.savefig("disegno.png",dpi=120)
