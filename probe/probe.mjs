import { chromium } from 'playwright-core';
import fs from 'fs';
const js = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\n' + fs.readFileSync('Horizon/Resources/Extract.js','utf8');
const feeds = ['https://feeds.bbci.co.uk/news/rss.xml','https://www.theverge.com/rss/index.xml','https://feeds.arstechnica.com/arstechnica/index','https://www.quantamagazine.org/feed/','https://www.nasa.gov/feed/','https://www.theguardian.com/world/rss'];
const b = await chromium.launch({ channel: 'chrome' });
const un = s => s.replace(/<!\[CDATA\[|\]\]>/g,'').replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&quot;','"').replaceAll('&amp;','&');
const tool = await (await b.newContext()).newPage();
await Promise.all(feeds.map(async f => {
  const xml = await (await fetch(f)).text();
  const items = xml.split(/<(?:item|entry)[\s>]/).slice(1, 6);
  await Promise.all(items.map(async it => {
    const link = un((it.match(/<link>([\s\S]*?)<\/link>/) || it.match(/<link[^>]*rel="alternate"[^>]*href="([^"]+)"/) || [])[1] || '').trim();
    const get = n => un((it.match(new RegExp('<'+n+'[^>]*>([\\s\\S]*?)</'+n+'>')) || [])[1] || '');
    const c = get('content:encoded') || get('content'), d = get('description') || get('summary');
    const feed = c.length >= d.length ? c : d;
    const p = await (await b.newContext({viewport:{width:390,height:844}})).newPage();
    try {
      await p.goto(link, { waitUntil: 'load', timeout: 20000 }).catch(() => null); await p.waitForTimeout(1000);
      const r = await p.evaluate(s => new Function(s)(), js);
      if (link.includes('arstechnica')) console.log('PROBE STRUCT', link.slice(24,70), JSON.stringify(await p.evaluate(() => { const o = {}; for (const e of document.querySelectorAll('p')) { if ((e.textContent.match(/\S+/g)||[]).length < 15) continue; const q = e.parentElement; const k = q.localName + '.' + q.className + ' < ' + q.parentElement.localName + '.' + q.parentElement.className.slice(0,50) + ' in ' + (q.closest('article,main')?.localName); o[k] = (o[k]||0)+1; } return o; })));
      const out = await tool.evaluate(([feed, full]) => {
        const text = h => { const d = new DOMParser().parseFromString(h.replace(/<\/?(p|div|li|h\d|blockquote|br|figcaption|td)\b[^>]*>/gi, '\n$&'), 'text/html'); d.querySelectorAll('figure,style,script').forEach(e=>e.remove()); return d.body.textContent; };
        const key = s => (s.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []);
        const k = ' ' + key(text(full)).join(' ') + ' ';
        return { feedWords: key(text(feed)).length, fullWords: key(k).length, first: text(full).trim().replace(/\s+/g,' ').slice(0,60), last: text(full).trim().replace(/\s+/g,' ').slice(-60),
          paras: text(feed).split('\n').map(s=>s.trim()).filter(s=>key(s).length>=6).slice(0,3).map(s => (k.includes(' '+key(s).slice(0,8).join(' ')) ? 'IN      ' : 'MISSING ') + s.slice(0,60)) };
      }, [feed, r?.html || '']);
      console.log('PROBE', link.slice(0,70), JSON.stringify(out));
    } catch (e) { console.log('PROBE ERR', link, String(e).slice(0,150)); }
  }));
}));
await b.close();
