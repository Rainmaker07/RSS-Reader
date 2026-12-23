import { chromium } from 'playwright-core';
import fs from 'fs';
const js = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\n' + fs.readFileSync('Horizon/Resources/Extract.js','utf8');
const plain = fs.readFileSync('Horizon/Resources/Readability.js','utf8') + '\nconst r=new Readability(document.cloneNode(true)).parse(); return r?{html:r.content}:null;';
const b = await chromium.launch({ channel: 'chrome' });
const xml = await (await fetch('https://www.nasa.gov/feed/')).text();
const links = [...xml.matchAll(/<link>([^<]+)</g)].map(m=>m[1]).filter(l=>/apod/i.test(l)).slice(0,2);
console.log('PROBE links', links);
links.push('https://www.quantamagazine.org/why-does-nature-rhyme-20261218/');
await Promise.all(links.map(async link => {
  const p = await (await b.newContext({viewport:{width:390,height:844}})).newPage();
  const res = await p.goto(link, { waitUntil: 'load', timeout: 25000 }).catch(e => null);
  await p.waitForTimeout(1500);
  for (const [name, src] of [['OLD', plain], ['NEW', js]]) {
    const r = await p.evaluate(src => { const o = new Function(src)(); if (!o) return null;
      const d = new DOMParser().parseFromString(o.html, 'text/html');
      const out = []; const walk = (e, n) => { for (const c of e.children) { out.push(' '.repeat(n) + c.tagName + ' ' + c.textContent.replace(/\s+/g,' ').trim().slice(0,40)); if (n < 9 && out.length < 60) walk(c, n+1); } };
      walk(d.body, 0); return out.slice(0,60).join('\n'); }, src);
    console.log(('=== ' + name + ' ' + res?.status() + ' ' + link + '\n' + r).replace(/^/gm, 'PROBE '));
  }
}));
await b.close();
