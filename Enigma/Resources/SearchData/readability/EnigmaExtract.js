// Enigma's article extraction (F29, spec §4). Runs after Readability.js and
// Readability-readerable.js in one callAsyncJavaScript body, in the isolated
// "EnigmaExtract" content world of a sealed WKWebView: page scripts are off and
// every load is blocked. `pageHTML` (an argument) is the page's HTML, read here
// only as a string to find JSON-LD, which WebKit leaves out of the DOM when page
// scripts are off (CP0 Q2). Returns a JSON string; nothing else leaves this world.

const MAX_TOTAL_CHARACTERS = 200000; // D68
const MAX_BLOCK_CHARACTERS = 20000;
const MAX_JSONLD_BLOCKS = 20;
const MAX_JSONLD_CHARACTERS = 200000;
const MIN_VISIBLE_CHARACTERS = 250;

const SKIPPED = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "MATH", "IMG", "PICTURE", "VIDEO",
  "AUDIO", "IFRAME", "OBJECT", "EMBED", "CANVAS", "BUTTON", "INPUT", "SELECT", "TEXTAREA", "FORM", "NAV", "HEAD",
  "SOURCE", "TRACK", "MAP", "AREA"]);

function collapse(text) {
  return (text || "").replace(/\s+/g, " ").trim();
}

// MARK: Metadata

const metas = new Map();
for (const meta of document.querySelectorAll("meta")) {
  const key = (meta.getAttribute("property") || meta.getAttribute("name") || meta.getAttribute("itemprop") ||
    meta.getAttribute("http-equiv") || "").trim().toLowerCase();
  const content = meta.getAttribute("content");
  if (key && content && content.trim() && !metas.has(key)) metas.set(key, content.trim());
}
function metaValue(...keys) {
  for (const key of keys) {
    if (metas.has(key)) return metas.get(key);
  }
  return null;
}

// JSON-LD, by string scan of the HTML.
const jsonLDNodes = [];
(function scanJSONLD() {
  if (typeof pageHTML !== "string") return;
  // One pass forward: a single pattern for the whole element would search to the end of the page
  // again for every tag that is never closed.
  const opening = /<script\b/gi;
  const closing = /<\/script\s*>/gi;
  let count = 0;
  while (count < MAX_JSONLD_BLOCKS && opening.exec(pageHTML) !== null) {
    const tagEnd = pageHTML.indexOf(">", opening.lastIndex);
    if (tagEnd < 0) break;
    const tag = pageHTML.slice(opening.lastIndex, tagEnd);
    opening.lastIndex = tagEnd + 1;
    if (!/\btype\s*=\s*["']?application\/ld\+json/i.test(tag)) continue;
    closing.lastIndex = tagEnd + 1;
    const end = closing.exec(pageHTML);
    if (end === null) break;
    opening.lastIndex = closing.lastIndex;
    count += 1;
    const source = pageHTML.slice(tagEnd + 1, end.index);
    if (source.length > MAX_JSONLD_CHARACTERS) continue;
    let data;
    try {
      data = JSON.parse(source.replace(/^\s*<!--/, "").replace(/-->\s*$/, ""));
    } catch (error) {
      continue;
    }
    const stack = [data];
    let visited = 0;
    while (stack.length && visited < 500) {
      const node = stack.pop();
      visited += 1;
      if (Array.isArray(node)) {
        for (let index = node.length - 1; index >= 0; index -= 1) stack.push(node[index]);
      } else if (node && typeof node === "object") {
        if (node["@type"]) jsonLDNodes.push(node);
        if (node["@graph"]) stack.push(node["@graph"]);
      }
    }
  }
})();

function types(node) {
  const value = node["@type"];
  return (Array.isArray(value) ? value : [value]).filter((type) => typeof type === "string");
}
function isArticleType(type) {
  return /(Article|BlogPosting|Posting|Report)$/.test(type);
}
const articleNodes = jsonLDNodes.filter((node) => types(node).some(isArticleType));
const pageNodes = jsonLDNodes.filter((node) => types(node).some((type) => /Page$/.test(type)));
function jsonLDValues(nodes, key) {
  return nodes.map((node) => node[key]).filter((value) => typeof value === "string" && value.trim());
}
function names(value) {
  const list = Array.isArray(value) ? value : [value];
  return list
    .map((item) => (typeof item === "string" ? item : item && typeof item.name === "string" ? item.name : null))
    .filter((name) => name && name.trim() && !/^https?:/i.test(name.trim()))
    .map(collapse);
}

// MARK: Text the page hides
//
// What a person who opens the page doesn't see: they'd never notice it in what a model read. Judged
// from this page alone, since its separate stylesheets and scripts aren't loaded. Where those could
// show the text after all, it stays: a color when there's a stylesheet, a fade-in when there's a script.

const stylesheets = document.querySelector('link[rel~="stylesheet" i]') !== null ||
  Array.from(document.querySelectorAll("style")).some((style) => /@import/i.test(style.textContent));
// WebKit leaves script elements out too, so they're found in the HTML. JSON is data, not a script.
const scripts = typeof pageHTML === "string" &&
  (pageHTML.match(/<script\b[^<>]*/gi) || []).some((tag) => !/\btype\s*=\s*["']?application\/(ld\+)?json/i.test(tag));
// Not read themselves, but some sites put the whole page in one.
const WRAPPERS = new Set(["FORM", "NAV", "BUTTON"]);
const PICTURES = new Set(["IMG", "PICTURE", "VIDEO", "SVG", "CANVAS", "IFRAME", "OBJECT", "EMBED"]);
// Further to the side than a screen is wide, in points.
const FAR = 3000;

// A CSS color's red, green, blue and alpha. One in another form, such as `oklch()`, is drawn to find out.
const knownColors = new Map();
let paper = null;
function channels(color) {
  let values = knownColors.get(color);
  if (values) return values;
  const parts = /^rgba?\(([^)]*)\)$/.exec(color);
  values = parts ? parts[1].split(/[\s,\/]+/).filter(Boolean).map(Number) : [];
  if (values.length < 3 || values.some(Number.isNaN)) {
    paper ??= new OffscreenCanvas(1, 1).getContext("2d", { willReadFrequently: true });
    paper.clearRect(0, 0, 1, 1);
    paper.fillStyle = color;
    paper.fillRect(0, 0, 1, 1);
    values = Array.from(paper.getImageData(0, 0, 1, 1).data);
    values[3] /= 255;
  } else if (values.length === 3) values.push(1);
  knownColors.set(color, values);
  return values;
}
function looksLike(color, other) {
  return [0, 1, 2].every((index) => Math.abs(color[index] - other[index]) <= 16);
}

// The page as it is a moment after it opens: every section laid out, and nothing still moving in.
function settle() {
  if (/content-visibility/i.test(pageHTML)) {
    const waiting = Array.from(document.body.querySelectorAll("*"))
      .filter((element) => getComputedStyle(element).contentVisibility === "auto");
    for (const element of waiting) element.style.setProperty("content-visibility", "visible", "important");
  }
  for (const animation of document.getAnimations()) {
    // One that never ends can't be finished, so its text is judged without it. Nor is one that follows
    // scrolling: the page opens at its start.
    try {
      if (animation.timeline === document.timeline) animation.finish();
      else animation.cancel();
    } catch { animation.cancel(); }
  }
  // Pictures aren't loaded, so one without a size of its own would leave none for the text over it.
  const flat = Array.from(document.querySelectorAll("img, video"))
    .filter((picture) => picture.getBoundingClientRect().height === 0);
  for (const picture of flat) picture.style.setProperty("min-height", "300px", "important");
}

// The IDs of what a button or tab that can be seen opens.
function openedByClick() {
  const ids = new Set();
  for (const control of document.querySelectorAll("[aria-controls]")) {
    const box = control.getBoundingClientRect();
    if (box.width <= 1 || box.height <= 1 || getComputedStyle(control).visibility !== "visible") continue;
    for (const id of control.getAttribute("aria-controls").split(/\s+/).filter(Boolean)) ids.add(id);
  }
  return ids;
}

// How much of what's behind an element's contents they cover, from 0 to 1.
function strength(style) {
  const [, amount, percent] = /\bopacity\(([\d.]+)(%?)\)/.exec(style.filter) || [null, "1", ""];
  return Number(style.opacity) * Number(amount) / (percent ? 100 : 1);
}

// Whether everything in an element is out of sight.
function hidesContents(style) {
  if (style.display === "none" || style.contentVisibility === "hidden") return true;
  if (style.position === "absolute" || style.position === "fixed") {
    const clip = /^rect\(([^)]*)\)$/.exec(style.clip);
    const [top, right, bottom, left] = clip ? clip[1].split(/[\s,]+/).map(parseFloat) : [];
    if (right - left <= 1 || bottom - top <= 1) return true;
  }
  // A shape whose corners are all one point is empty.
  const corners = /^polygon\((?:\w+, )?(.*)\)$/.exec(style.clipPath);
  return /^inset\((?:[5-9]\d|100)(?:\.\d+)?%/.test(style.clipPath) || /^circle\(0(px|%)?[ )]/.test(style.clipPath) ||
    (corners !== null && new Set(corners[1].split(/,\s*/)).size === 1);
}

// Whether an element cuts off what's in it and has no room to show any.
function isEmptyWindow(element, style) {
  if (style.overflowX === "visible" && style.overflowY === "visible") return false;
  if (style.display === "inline" || style.display === "contents") return false;
  // A pane that scrolls may get its height from a separate stylesheet.
  if (stylesheets && /auto|scroll/.test(style.overflowX + style.overflowY)) return false;
  const box = element.getBoundingClientRect();
  return box.width <= 3 || box.height <= 3;
}

// Whether what a button opens is closed.
function isClosed(element, style) {
  return hidesContents(style) || strength(style) < 0.05 || style.visibility !== "visible" ||
    element.getBoundingClientRect().height <= 3;
}

// What's behind an element's text: a color, or null when that can't be told, as over a picture.
function backdrop(element, style, behind) {
  if (style.backgroundImage !== "none") return null;
  const color = channels(style.backgroundColor);
  return color[3] === 0 ? behind : color[3] === 1 ? color : null;
}

// Everything on the page that draws a color or a picture, with where it is. Few pages need it.
let drawnBoxes = null;
function findDrawnBoxes() {
  const boxes = [];
  function add(element, style, area, isPseudo) {
    const color = channels(style.backgroundColor);
    const isPicture = style.backgroundImage !== "none" || (!isPseudo && PICTURES.has(element.tagName.toUpperCase()));
    if (isPicture || color[3] > 0) boxes.push({ element, isPseudo, area, color: isPicture ? null : color });
  }
  for (const element of [document.documentElement, document.body, ...document.body.querySelectorAll("*")]) {
    const style = getComputedStyle(element);
    if (style.display === "none" || style.visibility !== "visible") continue;
    const place = element.getBoundingClientRect();
    const around = (element.offsetParent || document.body).getBoundingClientRect();
    const isPlaced = style.position === "absolute" || style.position === "fixed";
    // Pictures aren't loaded, so one that takes its size from its file has none here.
    add(element, style, isPlaced && (place.width === 0 || place.height === 0) ? around : place, false);
    for (const name of ["::before", "::after"]) {
      const pseudo = getComputedStyle(element, name);
      if (pseudo.content === "none" || pseudo.content === "normal" || pseudo.display === "none" ||
        !/absolute|fixed/.test(pseudo.position)) continue;
      add(element, pseudo, style.position === "static" ? around : place, true);
    }
  }
  return boxes;
}

// Whether something that isn't around a text, such as a picture under it, may be its background.
function hasOtherBackdrop(node, box, color) {
  drawnBoxes ??= findDrawnBoxes();
  const x = box.left + box.width / 2, y = box.top + box.height / 2;
  return drawnBoxes.some(({ element, isPseudo, area, color: drawn }) =>
    area.left <= x && x <= area.right && area.top <= y && y <= area.bottom &&
    (isPseudo || !element.contains(node)) && !(drawn && looksLike(drawn, color)));
}

// Whether a text lies beside the page, where nobody scrolls. A wide table, a long line of code and a
// row of slides reach far too, but nothing moved them there.
let isRightToLeft = false;
function isBeside(node, box) {
  if (isRightToLeft ? box.left >= innerWidth : box.right <= 0) return true;
  if (isRightToLeft ? box.right > innerWidth - FAR : box.left < FAR) return false;
  const away = (points) => (isRightToLeft ? -1 : 1) * parseFloat(points) >= innerWidth;
  let isMoved = false;
  for (let element = node.parentElement; element && element !== document.body; element = element.parentElement) {
    const style = getComputedStyle(element);
    if (parseFloat(style.textIndent) >= innerWidth) return true;
    isMoved ||= (style.position !== "static" && away(style.left)) || away(style.translate) ||
      away(new DOMMatrix(style.transform).m41) ||
      parseFloat(isRightToLeft ? style.marginRight : style.marginLeft) >= innerWidth;
    if (style.overflowX === "auto" || style.overflowX === "scroll") return false;
  }
  return isMoved;
}

// Whether an element's own text is out of sight. `opener` is the visibility of what a person can open
// around it, or null.
function hidesText(node, style, behind, opener) {
  if ((style.visibility !== "visible" && style.visibility !== opener) || parseFloat(style.fontSize) < 2) return true;
  const range = document.createRange();
  range.selectNodeContents(node);
  const box = range.getBoundingClientRect();
  if (!stylesheets && behind) {
    const color = channels(style.webkitTextFillColor || style.color);
    if (color[3] < 0.05 || (looksLike(color, behind) && !hasOtherBackdrop(node, box, color))) return true;
  }
  // What's closed isn't drawn yet, or waits beside the page.
  if (opener) return false;
  return (box.width === 0 && box.height === 0) || box.height < 2 || box.bottom <= 0 || isBeside(node, box);
}

// A copy of the page without its hidden text, or null when it hides none.
function withoutHiddenText() {
  if (!document.body) return null;
  settle();
  const mark = "data-enigma-hidden";
  const root = getComputedStyle(document.documentElement);
  isRightToLeft = root.direction === "rtl" || getComputedStyle(document.body).direction === "rtl";
  // White, or nearly black on a page that follows the Mac's dark mode.
  const sample = document.documentElement.appendChild(document.createElement("div"));
  sample.style.backgroundColor = "Canvas";
  const canvas = channels(getComputedStyle(sample).backgroundColor);
  sample.remove();
  const opened = openedByClick();
  let found = false;
  const waiting = [{ element: document.body, behind: backdrop(document.documentElement, root, canvas), opener: null, cut: "", shown: 1 }];
  while (waiting.length) {
    let { element, behind, opener, cut, shown } = waiting.pop();
    const tag = element.tagName.toUpperCase();
    if (SKIPPED.has(tag) && !WRAPPERS.has(tag)) continue;
    const style = getComputedStyle(element);
    const opens = tag === "DETAILS" ? !element.open :
      opened.has(element.id) && (cut !== "" || isClosed(element, style));
    shown = opens ? 1 : shown * strength(style);
    if (opens) {
      opener = style.visibility;
      cut = "";
    } else if (hidesContents(style) || (!scripts && shown < 0.05)) {
      element.setAttribute(mark, style.display === "none" ? "none" : "all");
      found = true;
      continue;
    }
    // `cut` says an element around this one shows nothing: of its "flow", which something placed on
    // the page by itself isn't part of, or of "all" it holds.
    if (style.position === "fixed" || (style.position === "absolute" && cut === "flow")) cut = "";
    else if (cut && style.position !== "static") cut = "all";
    if (!cut && !opener && isEmptyWindow(element, style)) cut = style.position === "static" ? "flow" : "all";
    behind = backdrop(element, style, behind);
    let judged = false;
    for (const child of element.childNodes) {
      if (child.nodeType === Node.ELEMENT_NODE) waiting.push({ element: child, behind, opener, cut, shown });
      else if (!judged && child.nodeType === Node.TEXT_NODE && /\S/.test(child.data)) {
        judged = true;
        if (cut || hidesText(child, style, behind, opener)) {
          element.setAttribute(mark, "text");
          found = true;
        }
      }
    }
  }
  if (!found) return null;
  const page = document.cloneNode(true);
  for (const element of page.querySelectorAll(`[${mark}]`)) {
    // A gap stays, or 1<hidden>+</hidden>¼ would read as 11/4. What isn't laid out leaves none.
    if (element.getAttribute(mark) === "none") element.remove();
    else if (element.getAttribute(mark) === "all") element.replaceWith(" ");
    else for (const child of element.childNodes) if (child.nodeType === Node.TEXT_NODE) child.data = " ";
  }
  return page;
}

// MARK: Readability

// A field named "tagName" or the like stands in for its form's own property, which everything below reads.
for (const field of document.querySelectorAll("form input[name], form img[name]")) {
  if (field.getAttribute("name") in HTMLFormElement.prototype) field.removeAttribute("name");
}
const readerable = isProbablyReaderable(document);
const read = (page) => new Readability(page, { serializer: (element) => element }).parse();
const visiblePage = withoutHiddenText();
let article = read(visiblePage || document.cloneNode(true));
// Next to nothing is left of a page that stays hidden until its scripts run, so it's read as it is.
if (visiblePage && (!article || article.length < MIN_VISIBLE_CHARACTERS)) article = read(document.cloneNode(true)) || article;

// MARK: Dates (D62)

const publishedTimes = [];
const modifiedTimes = [];
function addTime(list, value) {
  if (typeof value === "string" && value.trim() && !list.includes(value.trim())) list.push(value.trim());
}
addTime(publishedTimes, metaValue("article:published_time"));
for (const value of jsonLDValues(articleNodes, "datePublished")) addTime(publishedTimes, value);
for (const value of jsonLDValues(pageNodes, "datePublished")) addTime(publishedTimes, value);
for (const value of jsonLDValues(articleNodes, "dateCreated")) addTime(publishedTimes, value);
if (article) addTime(publishedTimes, article.publishedTime);
for (const element of document.querySelectorAll('[itemprop="datePublished"]')) {
  addTime(publishedTimes, element.getAttribute("content") || element.getAttribute("datetime") || element.textContent);
}
addTime(publishedTimes, metaValue("parsely-pub-date", "sailthru.date", "dc.date.issued", "dcterms.created",
  "dc.date", "dcterms.date", "og:published_time", "date", "pubdate", "publish-date", "publish_date",
  "publication_date"));
const pubdate = document.querySelector("time[pubdate][datetime]");
if (pubdate) addTime(publishedTimes, pubdate.getAttribute("datetime"));
const firstTime = document.querySelector("time[datetime]");
if (firstTime) addTime(publishedTimes, firstTime.getAttribute("datetime"));

addTime(modifiedTimes, metaValue("article:modified_time", "og:updated_time"));
for (const value of jsonLDValues(articleNodes, "dateModified")) addTime(modifiedTimes, value);
for (const value of jsonLDValues(pageNodes, "dateModified")) addTime(modifiedTimes, value);
for (const element of document.querySelectorAll('[itemprop="dateModified"]')) {
  addTime(modifiedTimes, element.getAttribute("content") || element.getAttribute("datetime") || element.textContent);
}
addTime(modifiedTimes, metaValue("last-modified", "dcterms.modified"));

// MARK: Title and site

function firstName(...candidates) {
  for (const candidate of candidates) {
    const text = collapse(candidate);
    if (text) return text;
  }
  return null;
}
const publisherNames = articleNodes.flatMap((node) => names(node.publisher));
const siteName = firstName(article && article.siteName, metaValue("og:site_name"), publisherNames[0],
  metaValue("application-name"));
const title = firstName(article && article.title, document.title) || "";

// MARK: Blocks

const blocks = [];
let totalCharacters = 0;

function push(kind, raw) {
  if (totalCharacters >= MAX_TOTAL_CHARACTERS) return;
  let text = kind === "code" ? (raw || "").replace(/^\n+/, "").replace(/\s+$/, "") : collapse(raw);
  if (!text) return;
  if (text.length > MAX_BLOCK_CHARACTERS) text = text.slice(0, MAX_BLOCK_CHARACTERS);
  blocks.push({ kind, text });
  totalCharacters += text.length;
}

const BLOCK_LEVEL = new Set(["P", "H1", "H2", "H3", "H4", "H5", "H6", "PRE", "UL", "OL", "LI", "DL", "DT", "DD",
  "TABLE", "THEAD", "TBODY", "TFOOT", "TR", "TD", "TH", "CAPTION", "DIV", "SECTION", "ARTICLE", "MAIN",
  "BLOCKQUOTE", "FIGURE", "FIGCAPTION", "HEADER", "FOOTER", "ASIDE", "DETAILS", "SUMMARY", "HR", "ADDRESS",
  "CENTER", "FIELDSET", "LEGEND", "HGROUP"]);

// Text of a node as a reader sees it: line breaks and block edges become spaces.
function textOf(node) {
  if (node.nodeType === Node.TEXT_NODE) return node.data;
  if (node.nodeType !== Node.ELEMENT_NODE) return "";
  const tag = node.tagName.toUpperCase();
  if (SKIPPED.has(tag)) return "";
  if (tag === "BR") return "\n";
  let text = "";
  for (const child of node.childNodes) text += textOf(child);
  return BLOCK_LEVEL.has(tag) ? " " + text + " " : text;
}

function walk(element) {
  let inline = "";
  const flush = () => {
    push("paragraph", inline);
    inline = "";
  };
  for (const child of element.childNodes) {
    if (child.nodeType === Node.TEXT_NODE) {
      inline += child.data;
      continue;
    }
    if (child.nodeType !== Node.ELEMENT_NODE) continue;
    const tag = child.tagName.toUpperCase();
    if (SKIPPED.has(tag)) continue;
    if (!BLOCK_LEVEL.has(tag)) {
      inline += textOf(child);
      continue;
    }
    flush();
    if (/^H[1-6]$/.test(tag)) push("heading", textOf(child));
    else if (tag === "P" || tag === "DT" || tag === "DD" || tag === "FIGCAPTION" || tag === "CAPTION" ||
      tag === "SUMMARY" || tag === "ADDRESS" || tag === "LEGEND") push("paragraph", textOf(child));
    else if (tag === "PRE") push("code", child.textContent);
    else if (tag === "LI") listItem(child);
    else if (tag === "TR") tableRow(child);
    else if (tag !== "HR") walk(child);
  }
  flush();
}

function listItem(item) {
  let text = "";
  const later = [];
  for (const child of item.childNodes) {
    const tag = child.nodeType === Node.ELEMENT_NODE ? child.tagName.toUpperCase() : "";
    if (tag === "UL" || tag === "OL" || tag === "PRE" || tag === "TABLE") later.push(child);
    else text += textOf(child);
  }
  push("listItem", text);
  for (const child of later) {
    if (child.tagName.toUpperCase() === "PRE") push("code", child.textContent);
    else walk(child);
  }
}

function tableRow(row) {
  const cells = Array.from(row.children)
    .filter((cell) => cell.tagName.toUpperCase() === "TD" || cell.tagName.toUpperCase() === "TH")
    .map((cell) => collapse(textOf(cell)))
    .filter((text) => text);
  push("tableRow", cells.join(" | "));
}

if (article && article.content) walk(article.content);

return JSON.stringify({
  title,
  siteName,
  publishedTimes,
  modifiedTimes,
  readerable,
  blocks,
});
