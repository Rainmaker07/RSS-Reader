import urllib.request,re,html
x=urllib.request.urlopen(urllib.request.Request('https://www.nasa.gov/feed/',headers={'User-Agent':'Horizon/1.0 (RSS reader; iOS)'})).read().decode()
items=x.split('<item>')[1:]
print('PROBE items',len(items),'with placeholder',sum('Preparations for Next Moonwalk' in i for i in items))
for i in items:
    k=i.find('Preparations for Next Moonwalk')
    t=re.search('<title>(.*?)</title>',i).group(1)
    if k<0: print('PROBE none',t); continue
    c=i.find('<content:encoded>')
    print('PROBE item',t,'content',c,'at',k)
    for l in re.sub(r'>[^<]{60,}<',lambda m:m.group(0)[:50]+'~<',i[max(c,k-1500):k+2600]).split('\n'): print('PROBE  ',l[:400])
    break
print('PROBE hidden styles',re.findall(r'style="[^"]*display[^"]*"',x)[:5])
