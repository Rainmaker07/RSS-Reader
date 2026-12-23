// Runs after Readability.js in the same function body, inside the publisher's
// page. Returns the story without the page around it, or null.

const wordsIn = text => (text.match(/\S+/g) || []).length;
const linkWords = e => [...e.querySelectorAll('a')].reduce((n, a) => n + wordsIn(a.textContent), 0);

const live = [...document.querySelectorAll('*')];

// Runs Readability on a copy. `groups` lists elements to join first, by position.
const read = groups => {
    const page = document.cloneNode(true);
    const all = [...page.querySelectorAll('*')];
    all.forEach((e, i) => e.setAttribute('data-horizon', i));
    for (const [first, ...rest] of groups) {
        for (const i of rest) {
            all[first].append(...all[i].childNodes);
            all[i].remove();
        }
    }
    live.forEach((e, i) => {
        // Icons lose the page's sizing and would fill the screen. Only the live page knows how big they are.
        if (e.localName !== 'svg') return;
        const box = e.getBoundingClientRect();
        if (box.width < 120 || box.height < 60) all[i].remove();
    });
    // Readability can mistake a site's menu trail for the start of the story.
    page.querySelectorAll('nav, [role="navigation"], [class*="breadcrumb" i], [id*="breadcrumb" i], [aria-label*="breadcrumb" i]')
        .forEach(e => { if (e !== page.body && !e.querySelector('article, h1')) e.remove(); });
    const found = new Readability(page, { serializer: e => e }).parse();
    return found && found.content;
};

let story = read([]);
if (!story) return null;

// Some sites split a story into several blocks with adverts between them, and
// Readability may keep only one. Join blocks that look like the ones it chose.
const isLong = e => e.localName === 'p' && wordsIn(e.textContent) >= 15;
const kept = new Set([...story.querySelectorAll('[data-horizon]')].map(e => Number(e.dataset.horizon)));
const position = new Map(live.map((e, i) => [e, i]));
const scope = e => e.closest('article, main, [role="main"]');
const isAlike = (a, b) => {
    const shared = [...a.classList].filter(c => b.classList.contains(c)).length;
    return a.localName === b.localName && shared > 0 && shared * 2 >= Math.min(a.classList.length, b.classList.length);
};
const blocks = live.filter(e => [...e.children].some(isLong));
const joined = new Set();
const groups = [];
for (const block of blocks) {
    if (joined.has(block) || ![...block.children].some(c => isLong(c) && kept.has(position.get(c)))) continue;
    const group = blocks.filter(e => e === block || !joined.has(e) && isAlike(e, block) && scope(e) === scope(block)
        && !e.contains(block) && !block.contains(e));
    if (!group.some(e => [...e.children].some(c => isLong(c) && !kept.has(position.get(c))))) continue;
    group.forEach(e => joined.add(e));
    groups.push(group.map(e => position.get(e)));
}
if (groups.length) {
    const whole = read(groups);
    if (whole && wordsIn(whole.textContent) > wordsIn(story.textContent)) story = whole;
}
[story, ...story.querySelectorAll('[data-horizon]')].forEach(e => e.removeAttribute('data-horizon'));

// A line that is only about comments ("16 Comments", "View comments") starts the
// page's footer: cut from there. The same line above the story stays, and so do
// comments mentioned in a sentence.
const commentLine = /^(\(?\d[\d,.]*\s*k?\)?\s*comments?|comments?\s*(\(?\s*\d[\d,.]*\s*k?\s*\)?)?:?|comments? on this \w+|(view|see|show|read|load|leave|add|post|write)\b.{0,16}\bcomments?(\s*\(?\d[\d,.]*\)?)?)$/i;
for (const e of story.querySelectorAll('p, div, section, footer, a, span, button, h1, h2, h3, h4, h5, h6, li')) {
    const text = e.textContent.replace(/\s+/g, ' ').trim();
    if (!(text.length <= 40 && commentLine.test(text)) && !(text.length <= 200 && /^follow topics and authors/i.test(text))) continue;
    const range = story.ownerDocument.createRange();
    range.selectNodeContents(story);
    range.setStartAfter(e);
    const after = wordsIn(range.toString());
    range.selectNodeContents(story);
    range.setEndBefore(e);
    const before = wordsIn(range.toString());
    if (before <= after || after >= Math.max(150, before / 2)) continue;
    range.selectNodeContents(story);
    range.setStartBefore(e);
    range.deleteContents();
    break;
}


// A page often puts a summary, byline, date, pictures and the writer's life story
// above the article. The feed shows where the article really begins.
const wordList = text => text.toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
const blockTags = 'p, div, li, h1, h2, h3, h4, h5, h6, blockquote, pre, td';
const spaced = e => {
    const copy = e.cloneNode(true);
    copy.querySelectorAll(blockTags + ', br').forEach(b => b.after(' '));
    return ' ' + wordList(copy.textContent).join(' ') + ' ';
};
const source = new DOMParser().parseFromString(feed, 'text/html').body;
source.querySelectorAll('figure, table, script, style, figcaption, h1, button').forEach(e => e.remove());
let lines = [...source.querySelectorAll(blockTags)].filter(e => !e.querySelector(blockTags));
if (!lines.length && source.textContent.trim()) {
    const p = source.ownerDocument.createElement('p');
    p.append(...source.childNodes);
    source.append(p);
    lines = [p];
}
const isNote = text => commentLine.test(text)
    || /^\d+ min(ute)?s? read$|^(continue reading|read (the )?(full|rest|more))\b|appeared first on/i.test(text);
const leafBlocks = () => [...story.querySelectorAll(blockTags)].filter(e => !e.querySelector(blockTags));
const cutBefore = e => {
    const range = story.ownerDocument.createRange();
    range.selectNodeContents(story);
    range.setEndBefore(e);
    if (wordsIn(range.toString()) < 250) range.deleteContents();
};
const first = lines.map(e => e.textContent.replace(/\s+/g, ' ').trim()).find(t => wordList(t).length >= 8 && !isNote(t));
const start = first && leafBlocks().find(e => spaced(e).includes(' ' + wordList(first).slice(0, 6).join(' ') + ' '));
if (start) cutBefore(start);

// Some pages say the same thing twice, once for wide screens and once for phones.
let above = '';
for (const e of leafBlocks()) {
    const list = wordList(e.textContent);
    const text = list.join(' ');
    if (!text) continue;
    if (text === above && list.length >= 8 && list.length < 50) e.remove();
    above = text;
}
// Short lines above the first real paragraph are bylines, dates and credits.
const body = leafBlocks().find(e => e.localName === 'p' && wordsIn(e.textContent) >= 15);
if (body) {
    for (const e of leafBlocks()) {
        if (e === body) break;
        if (e.matches('p, div') && wordsIn(e.textContent) < 8 && !e.querySelector('img, video, svg')) e.remove();
    }
}

// Advert labels, and the newsletter box some pages end with.
for (const e of leafBlocks()) {
    if (/^\s*(ad ?choices|advertising|advertisement)\s*$/i.test(e.textContent)) e.remove();
}
const signUp = leafBlocks().find(e => /^\s*(a free daily digest of|email \(required\))/i.test(e.textContent));
if (signUp) {
    const headings = [...story.querySelectorAll('h2, h3')].filter(h => h.compareDocumentPosition(signUp) & Node.DOCUMENT_POSITION_FOLLOWING);
    const range = story.ownerDocument.createRange();
    range.selectNodeContents(story);
    range.setStartBefore(headings.at(-1) || signUp);
    if (wordsIn(range.toString()) < 80) range.deleteContents();
}
story.querySelectorAll('button, input, select, textarea, dialog').forEach(e => e.remove());
// Notes meant only for screen readers on the original page.
story.querySelectorAll('a span').forEach(e => { if (/^\s*\(?opens (in )?(a )?new (tab|window)\)?\s*$/i.test(e.textContent)) e.remove(); });

// Short lists of links above the first real paragraph are menus.
const opening = [...story.querySelectorAll('p, div')].find(e =>
    !e.querySelector('p, div, ul, ol') && wordsIn(e.textContent) >= 15 && linkWords(e) * 2 < wordsIn(e.textContent));
if (opening) {
    story.querySelectorAll('ul, ol').forEach(list => {
        const isAbove = list.compareDocumentPosition(opening) & Node.DOCUMENT_POSITION_FOLLOWING;
        if (isAbove && !list.contains(opening) && !list.querySelector('img') && list.querySelector('a')
            && [...list.querySelectorAll('li')].every(i => wordsIn(i.textContent) <= 12)) list.remove();
    });
}
story.querySelectorAll('li').forEach(e => { if (!e.textContent.trim() && !e.querySelector('img, video')) e.remove(); });
story.querySelectorAll('ul, ol').forEach(e => { if (!e.children.length) e.remove(); });

// Nothing the reader is already looking at may disappear: whatever the feed had
// that the page's story lacks goes back in, after the line it used to follow.
// `feed` and `title` are the feed's own HTML and headline.
const own = story.textContent.replace(/\s+/g, ' ').trim();
const whole = spaced(story);
// Six words in a row count, so a line the publisher has since edited isn't doubled.
const runIn = (list, text) => {
    for (let i = 0; i === 0 || i + 6 <= list.length; i++) {
        const run = list.slice(i, i + 6).join(' ');
        if (text.includes(' ' + run + ' ')) return run;
    }
    return null;
};
const heading = wordList(title).join(' ');
let previous = null;
let added = null;
for (const line of lines) {
    const text = line.textContent.replace(/\s+/g, ' ').trim();
    const list = wordList(text);
    if (list.length < 3 || heading.startsWith(list.join(' ')) || commentLine.test(text)
        || /^\d+ min(ute)?s? read$|^(continue reading|read (the )?(full|rest|more))\b|appeared first on/i.test(text)) continue;
    const run = runIn(list, whole);
    if (run) { previous = run; added = null; continue; }
    const copy = story.ownerDocument.importNode(line, true);
    const wrapper = line.localName === 'li' ? 'ul' : line.parentElement.localName === 'blockquote' ? 'blockquote' : null;
    let block = copy;
    if (wrapper) {
        block = story.ownerDocument.createElement(wrapper);
        block.append(copy);
    }
    if (added) {
        added.after(block);
    } else if (previous) {
        let spot = [...story.querySelectorAll(blockTags)].find(e => !e.querySelector(blockTags) && spaced(e).includes(' ' + previous + ' '));
        spot = spot && (spot.closest('ul, ol, table') || spot);
        if (spot && spot !== story) spot.after(block); else story.append(block);
    } else {
        story.prepend(block);
    }
    added = block;
}

const lead = document.querySelector('meta[property="og:image"], meta[name="og:image"]');
return { html: story.innerHTML, page: own, image: lead ? new URL(lead.content, document.baseURI).href : '' };
