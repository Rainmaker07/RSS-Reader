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

const lead = document.querySelector('meta[property="og:image"], meta[name="og:image"]');
return { html: story.innerHTML, image: lead ? new URL(lead.content, document.baseURI).href : '' };
