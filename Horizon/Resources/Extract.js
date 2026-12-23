// Runs after Readability.js in the same function body, inside the publisher's
// page. Returns the story without the page around it, or null.

const wordsIn = text => (text.match(/\S+/g) || []).length;
const linkWords = e => [...e.querySelectorAll('a')].reduce((n, a) => n + wordsIn(a.textContent), 0);

const page = document.cloneNode(true);
// Icons lose the page's sizing and would fill the screen. Only the live page knows how big they are.
const drawings = [...page.querySelectorAll('svg')];
[...document.querySelectorAll('svg')].map(e => e.getBoundingClientRect())
    .forEach((box, i) => { if (box.width < 120 || box.height < 60) drawings[i].remove(); });
// Readability can mistake a site's menu trail for the start of the story.
page.querySelectorAll('nav, [role="navigation"], [class*="breadcrumb" i], [id*="breadcrumb" i], [aria-label*="breadcrumb" i]')
    .forEach(e => { if (e !== page.body && !e.querySelector('article, h1')) e.remove(); });

const found = new Readability(page, { serializer: e => e }).parse();
if (!found || !found.content) return null;
const story = found.content;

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
