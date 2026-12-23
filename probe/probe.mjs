import { chromium } from 'playwright-core';
import fs from 'fs';
const js = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\n' + fs.readFileSync('Horizon/Resources/Extract.js','utf8');
const un = s => s.replace(/<!\[CDATA\[|\]\]>/g,'').replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&quot;','"').replaceAll('&#8217;','’').replaceAll('&amp;','&');
const xml = await (await fetch('https://www.theverge.com/rss/index.xml')).text();
let items = xml.split(/<entry[\s>]/).slice(1);
const ars = await (await fetch('https://feeds.arstechnica.com/arstechnica/index')).text();
const arsItem = ars.split(/<item[\s>]/).slice(1).filter(i => /avoid-americanisms/.test(i)).map(i => `<link rel="alternate" href="${i.match(/<link>([^<]*)/)[1]}"/><content>${i.match(/<content:encoded>([\s\S]*?)<\/content:encoded>/)[1]}</content>`);
const tesla = items.filter(i => /cybercab-private/.test(i));
items = [...tesla, ...arsItem, ...items.filter(i => !/cybercab-private/.test(i)).slice(0, 3)];
const b = await chromium.launch({ channel: 'chrome' });
for (const it of items) {
  const link = un((it.match(/<link[^>]*rel="alternate"[^>]*href="([^"]+)"/) || [])[1] || '');
  const feed = un((it.match(/<content[^>]*>([\s\S]*?)<\/content>/) || it.match(/<summary[^>]*>([\s\S]*?)<\/summary>/) || [])[1] || '');
  const p = await (await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148' })).newPage();
  await p.goto(link, { waitUntil: 'load', timeout: 20000 }).catch(() => null); await p.waitForTimeout(1500);
  const r = await p.evaluate(([s, feed]) => { const o = new Function('feed', 'title', s)(feed, ''); if (!o) return null;
    const d = new DOMParser().parseFromString(o.html, 'text/html');
    return [...d.querySelectorAll('p,li,h2,h3,img,figcaption,blockquote,div')].filter(e => e.localName === 'img' || !e.querySelector('p,li,div,h2,h3,img') && e.textContent.trim()).slice(0, 6)
      .map(e => { const up = []; for (let q = e; q && q !== d.body && up.length < 3; q = q.parentElement) up.push(q.localName + (q.className ? '.' + String(q.className).split(' ')[0] : '')); return up.join('<') + ' | ' + e.textContent.replace(/\s+/g,' ').trim().slice(0, 50); }); }, [js, feed]);
  console.log(('=== ' + link.slice(24, 80) + '\nFEED ' + feed.replace(/\s+/g,' ').slice(0, 500) + '\n' + (r || []).join('\n')).replace(/^/gm, 'PROBE '));
  await p.context().close();
}
await b.close();
