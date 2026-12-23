import { webkit, devices } from 'playwright-core';
import fs from 'fs';
const js = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\n' + fs.readFileSync('Horizon/Resources/Extract.js','utf8');
const un = s => s.replace(/<!\[CDATA\[|\]\]>/g,'').replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&quot;','"').replaceAll('&#8217;','’').replaceAll('&amp;','&');
const xml = await (await fetch('https://www.theverge.com/rss/index.xml')).text();
const items = xml.split(/<entry[\s>]/).slice(1, 11);
const b = await webkit.launch();
const tool = await (await b.newContext()).newPage();
for (let n = 0; n < items.length; n += 3) await Promise.all(items.slice(n, n+3).map(async it => {
  const link = un((it.match(/<link[^>]*rel="alternate"[^>]*href="([^"]+)"/) || [])[1] || '');
  const feed = un((it.match(/<content[^>]*>([\s\S]*?)<\/content>/) || it.match(/<summary[^>]*>([\s\S]*?)<\/summary>/) || [])[1] || '');
  const p = await (await b.newContext({ ...devices['iPhone 13'] })).newPage();
  try {
    await p.goto(link, { waitUntil: 'load', timeout: 20000 }).catch(() => null); await p.waitForTimeout(1500);
    const r = await p.evaluate(s => new Function(s)(), js);
    const out = await tool.evaluate(([feed, full]) => {
      const doc = h => new DOMParser().parseFromString(h.replace(/<\/?(p|div|li|ul|ol|h\d|blockquote|br|td)\b[^>]*>/gi, '\n$&'), 'text/html');
      const text = h => { const d = doc(h); d.querySelectorAll('figure,style,script').forEach(e=>e.remove()); return d.body.textContent; };
      const key = s => (s.toLowerCase().match(/[\p{L}\p{N}]+/gu) || []);
      const k = ' ' + key(text(full)).join(' ') + ' ';
      const paras = text(feed).split('\n').map(s=>s.trim()).filter(s=>key(s).length>=3);
      return { feed: key(text(feed)).length, full: key(k).length, missing: paras.map((s,i)=>k.includes(' '+key(s).slice(0,8).join(' '))?null:i+'/'+paras.length+' '+s.slice(0,90)).filter(Boolean).slice(0,8) };
    }, [feed, r?.html || '']);
    console.log('PROBE', link.slice(24,90), JSON.stringify(out));
  } catch (e) { console.log('PROBE ERR', link, String(e).slice(0,150)); }
  await p.context().close();
}));
await b.close();
// rerun
