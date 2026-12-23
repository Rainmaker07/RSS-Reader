import { chromium } from 'playwright-core';
import fs from 'fs';
const js = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\n' + fs.readFileSync('Horizon/Resources/Extract.js','utf8');
const plain = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\nconst r=new Readability(document.cloneNode(true)).parse(); return r?{html:r.content}:null;';
const feeds = ['https://feeds.bbci.co.uk/news/rss.xml','https://www.theverge.com/rss/index.xml','https://feeds.arstechnica.com/arstechnica/index','https://daringfireball.net/feeds/main','https://www.quantamagazine.org/feed/','https://www.nasa.gov/feed/','https://www.theguardian.com/world/rss'];
const b = await chromium.launch({ channel: 'chrome' });
for (const f of feeds) {
  const xml = await (await fetch(f)).text();
  const items = xml.split(/<(?:item|entry)[\s>]/).slice(1, 5);
  console.log('PROBE ==', f, items.length, 'MEDIA', (items[0]||'').match(/<media:(content|thumbnail)[^>]*>/g)?.slice(0,2).map(s=>s.slice(0,160)));
  let n = 0;
  for (const it of items) {
    const link = (it.match(/<link>([^<]+)</) || it.match(/<link[^>]*rel="alternate"[^>]*href="([^"]+)"/) || [])[1]?.replace('<![CDATA[','').replace(']]>','').replaceAll('&amp;','&').trim();
    if (!link || n++ >= 3) continue;
    const p = await (await b.newContext({viewport:{width:390,height:844}, bypassCSP:true})).newPage();
    try {
      const res = await p.goto(link, { waitUntil: 'load', timeout: 25000 }).catch(e => null);
      await p.waitForTimeout(1500);
      for (const [name, src] of [['OLD', plain], ['NEW', js]]) {
        const r = await p.evaluate(src => { const o = new Function(src)(); if (!o) return null;
          const d = new DOMParser().parseFromString(o.html, 'text/html');
          const blocks = [...d.querySelectorAll('p,li,h1,h2,h3,h4,figcaption,img,button,blockquote')].filter(e=>!e.querySelector('p,li')).map(e => e.tagName + ':' + (e.tagName=='IMG' ? '' : e.textContent.replace(/\s+/g,' ').trim().slice(0,48)));
          return { words: d.body.textContent.split(/\s+/).length, image: (o.image||'').slice(0,90), top: blocks.slice(0,9), end: blocks.slice(-9) } }, src);
        console.log('PROBE', name, res?.status(), link.slice(0,90), JSON.stringify(r));
      }
    } catch (e) { console.log('PROBE ERR', link, String(e).slice(0,200)); }
    await p.close();
  }
}
await b.close();
