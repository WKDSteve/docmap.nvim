// TESTS/browser/page_dom.js — a DOM small enough to read, for running a whole generated page in plain `node`.
//
// The specs that need a real window have the sheets and TESTS/browser/trusted_types_check.js. This one is for what is
// about elements and state only (which rows exist, what they say, what is hidden): no browser, no package.
// There is no layout: `offsetParent` answers "displayed or not" from `hidden`, `style.display`, the `hide` class and the
// inactive `.view`. A selector outside the few forms below throws instead of matching nothing.
//
//   const page = openPage(html, { hash: "#tab=tree" });
//   page.document, page.window, page.flush() (due timers), page.go(hash) (a followed address), page.errors

"use strict";
const vm = require("vm");

const VOID = new Set("area base br col embed hr img input link meta source track wbr".split(" "));
const SVG_NS = "http://www.w3.org/2000/svg";
const dash = (k) => "data-" + k.replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());

const compiled = new Map();
function compile(selector) {
  if (compiled.has(selector)) return compiled.get(selector);
  const list = selector.split(",").map((one) => {
    const parts = [];
    let comb = " ";
    let s = one.trim();
    while (s) {
      const tests = [];
      for (;;) {
        let m;
        if ((m = /^:scope/.exec(s))) tests.push((e, scope) => e === scope);
        else if ((m = /^:not\(\.([\w-]+)\)/.exec(s))) { const c = m[1]; tests.push((e) => !e.classList.contains(c)); }
        else if ((m = /^:focus-visible/.exec(s))) tests.push((e) => e.ownerDocument.activeElement === e);
        else if ((m = /^\[([\w-]+)(?:(\^?)="((?:[^"\\]|\\.)*)")?\]/.exec(s))) {
          const name = m[1], prefix = m[2], raw = m[3];
          const value = raw === undefined ? null : raw.replace(/\\(.)/g, "$1");
          tests.push((e) => {
            const v = e.getAttribute(name);
            return v !== null && (value === null || (prefix ? v.startsWith(value) : v === value));
          });
        }
        else if ((m = /^\.((?:[\w-]|\\.)+)/.exec(s))) { const c = m[1]; tests.push((e) => e.classList.contains(c)); }
        else if ((m = /^#((?:[\w-]|\\.)+)/.exec(s))) { const i = m[1].replace(/\\(.)/g, "$1"); tests.push((e) => e.id === i); }
        else if ((m = /^[a-zA-Z][\w-]*/.exec(s))) { const n = m[0].toLowerCase(); tests.push((e) => e.localName.toLowerCase() === n); }
        else break;
        s = s.slice(m[0].length);
      }
      if (!tests.length) throw new Error("page_dom: selector not supported: " + selector);
      parts.push({ comb, tests });
      const next = /^\s*(>)?\s*/.exec(s);
      comb = next[1] ? ">" : " ";
      s = s.slice(next[0].length);
    }
    return parts;
  });
  const is = (e, part, scope) => part.tests.every((f) => f(e, scope));
  const chain = (e, parts, i, scope) => {
    if (!is(e, parts[i], scope)) return false;
    if (i === 0) return true;
    let p = e.parentNode;
    if (parts[i].comb === ">") return !!p && p.nodeType === 1 && chain(p, parts, i - 1, scope);
    for (; p && p.nodeType === 1; p = p.parentNode) if (chain(p, parts, i - 1, scope)) return true;
    return false;
  };
  const fn = (e, scope) => list.some((parts) => chain(e, parts, parts.length - 1, scope));
  compiled.set(selector, fn);
  return fn;
}

class Target {
  constructor() { this._on = {}; }
  addEventListener(type, fn, opt) { (this._on[type] = this._on[type] || []).push({ fn, capture: opt === true || !!(opt && opt.capture) }); }
  removeEventListener(type, fn) { this._on[type] = (this._on[type] || []).filter((l) => l.fn !== fn); }
  _fire(ev, capture) {
    ev.currentTarget = this;
    for (const l of (this._on[ev.type] || []).slice()) {
      if (capture === null || l.capture === capture) l.fn.call(this, ev);
    }
  }
}

class Node extends Target {
  constructor(doc, type) { super(); this.ownerDocument = doc; this.nodeType = type; this.childNodes = []; this.parentNode = null; }
  _detach() { const p = this.parentNode; if (p) { p.childNodes.splice(p.childNodes.indexOf(this), 1); this.parentNode = null; } }
  insertBefore(node, ref) {
    const list = node.nodeType === 11 ? node.childNodes.slice() : [node];
    for (const n of list) {
      n._detach();
      n.parentNode = this;
      if (ref) this.childNodes.splice(this.childNodes.indexOf(ref), 0, n); else this.childNodes.push(n);
    }
    return node;
  }
  appendChild(node) { return this.insertBefore(node, null); }
  append(...nodes) { for (const n of nodes) this.appendChild(typeof n === "string" ? this.ownerDocument.createTextNode(n) : n); }
  removeChild(node) { node._detach(); return node; }
  replaceChildren(...nodes) { for (const c of this.childNodes) c.parentNode = null; this.childNodes = []; this.append(...nodes); }
  remove() { this._detach(); }
  contains(node) { for (; node; node = node.parentNode) if (node === this) return true; return false; }
  _sibling(step) { const p = this.parentNode; return p ? p.childNodes[p.childNodes.indexOf(this) + step] || null : null; }
  get nextSibling() { return this._sibling(1); }
  get previousSibling() { return this._sibling(-1); }
  get firstChild() { return this.childNodes[0] || null; }
  get lastChild() { return this.childNodes[this.childNodes.length - 1] || null; }
  get children() { return this.childNodes.filter((c) => c.nodeType === 1); }
  get firstElementChild() { return this.children[0] || null; }
  get textContent() { return this.nodeType === 3 ? this.nodeValue : this.childNodes.map((c) => c.textContent).join(""); }
  set textContent(v) { if (this.nodeType === 3) this.nodeValue = String(v); else this.replaceChildren(...(v === "" || v == null ? [] : [String(v)])); }
  querySelectorAll(selector) {
    const match = compile(selector), out = [];
    const walk = (n) => { for (const c of n.childNodes) if (c.nodeType === 1) { if (match(c, this)) out.push(c); walk(c); } };
    walk(this);
    return out;
  }
  querySelector(selector) {
    const match = compile(selector);
    const walk = (n) => {
      for (const c of n.childNodes) if (c.nodeType === 1) { if (match(c, this)) return c; const d = walk(c); if (d) return d; }
      return null;
    };
    return walk(this);
  }
}

class Element extends Node {
  constructor(doc, name, ns) {
    super(doc, 1);
    this.localName = name;
    this.tagName = ns === SVG_NS ? name : name.toUpperCase();
    this.namespaceURI = ns || "http://www.w3.org/1999/xhtml";
    this.attrs = new Map();
    this.style = { setProperty() {}, removeProperty() {} };
    this.scrollTop = this.scrollLeft = 0;
    this.clientWidth = 1200; this.clientHeight = 800; this.offsetWidth = 170; this.offsetHeight = 48;
    const el = this;
    const names = () => (el.getAttribute("class") || "").split(/\s+/).filter(Boolean);
    const put = (l) => el.setAttribute("class", l.join(" "));
    this.classList = {
      contains: (c) => names().includes(c),
      add: (...c) => put([...new Set([...names(), ...c])]),
      remove: (...c) => put(names().filter((n) => !c.includes(n))),
      toggle(c, force) { const on = force === undefined ? !this.contains(c) : !!force; if (on) this.add(c); else this.remove(c); return on; },
    };
    this.dataset = new Proxy({}, {
      get: (_, k) => { const v = typeof k === "string" ? el.getAttribute(dash(k)) : null; return v === null ? undefined : v; },
      set: (_, k, v) => { el.setAttribute(dash(k), v); return true; },
      has: (_, k) => el.hasAttribute(dash(k)),
      deleteProperty: (_, k) => { el.removeAttribute(dash(k)); return true; },
    });
  }
  getAttribute(k) { return this.attrs.has(k) ? this.attrs.get(k) : null; }
  setAttribute(k, v) { this.attrs.set(k, String(v)); }
  removeAttribute(k) { this.attrs.delete(k); }
  hasAttribute(k) { return this.attrs.has(k); }
  get className() { return this.getAttribute("class") || ""; }
  set className(v) { this.setAttribute("class", v); }
  get id() { return this.getAttribute("id") || ""; }
  set id(v) { this.setAttribute("id", v); }
  get hidden() { return this.hasAttribute("hidden"); }
  set hidden(v) { if (v) this.setAttribute("hidden", ""); else this.removeAttribute("hidden"); }
  get value() { return this._value !== undefined ? this._value : this.getAttribute("value") || ""; }
  set value(v) { this._value = String(v); }
  get tabIndex() { return Number(this.getAttribute("tabindex") || -1); }
  set tabIndex(v) { this.setAttribute("tabindex", v); }
  matches(selector) { return compile(selector)(this, this); }
  closest(selector) { for (let e = this; e && e.nodeType === 1; e = e.parentNode) if (e.matches(selector)) return e; return null; }
  insertAdjacentElement(where, e) {
    if (where === "afterend") this.parentNode.insertBefore(e, this.nextSibling);
    else if (where === "beforebegin") this.parentNode.insertBefore(e, this);
    else throw new Error("page_dom: insertAdjacentElement " + where);
    return e;
  }
  get offsetParent() {
    for (let e = this; e && e.nodeType === 1; e = e.parentNode) {
      if (e.hidden || e.style.display === "none" || e.classList.contains("hide")) return null;
      if (e.classList.contains("view") && !e.classList.contains("active")) return null;
      if (e.localName === "body") return e;
    }
    return null;
  }
  getBoundingClientRect() { return { left: 0, top: 0, right: 170, bottom: 48, width: 170, height: 48 }; }
  focus() { this.ownerDocument.activeElement = this; }
  blur() { this.ownerDocument.activeElement = this.ownerDocument.body; }
  scrollIntoView() { this.ownerDocument.scrolledTo = this; }
  scrollTo() {}
  select() {}
  click() { this.fire("click"); }
  // Capture down, then bubble up, as far as `stopPropagation` lets it.
  fire(type, init) {
    const ev = Object.assign({ type, target: this, button: 0, bubbles: true, defaultPrevented: false, _stop: false,
      preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this._stop = true; } }, init);
    const path = [];
    for (let n = this; n; n = n.parentNode) path.push(n);
    path.push(this.ownerDocument.defaultView);
    for (const n of path.slice(1).reverse()) { if (ev._stop) return ev; n._fire(ev, true); }
    if (!ev._stop) this._fire(ev, null);
    for (const n of path.slice(1)) { if (ev._stop) return ev; n._fire(ev, false); }
    return ev;
  }
}

const ENT = { amp: "&", lt: "<", gt: ">", quot: '"', nbsp: "\u00a0", "#39": "'" };
const decode = (s) => s.replace(/&(#?\w+);/g, (m, n) => ENT[n] !== undefined ? ENT[n] : /^#\d+$/.test(n) ? String.fromCodePoint(+n.slice(1)) : m);

// The markup the generator writes itself: every element closed, every attribute quoted.
function parseInto(doc, root, html) {
  let at = root, pos = 0;
  const tag = /<(\/?)([a-zA-Z][\w-]*)((?:\s+[\w:-]+(?:="[^"]*")?)*)\s*\/?>/g;
  let m;
  while ((m = tag.exec(html))) {
    if (m.index > pos) at.appendChild(doc.createTextNode(decode(html.slice(pos, m.index))));
    pos = tag.lastIndex;
    const name = m[2].toLowerCase();
    if (m[1]) { while (at !== root && at.localName !== name) at = at.parentNode; if (at !== root) at = at.parentNode; continue; }
    const el = doc.createElement(name);
    for (const a of m[3].matchAll(/([\w:-]+)(?:="([^"]*)")?/g)) el.setAttribute(a[1], decode(a[2] || ""));
    at.appendChild(el);
    if (name === "script") {
      const end = html.indexOf("</script>", pos);
      el.appendChild(doc.createTextNode(html.slice(pos, end)));
      pos = tag.lastIndex = end + 9;
    } else if (!VOID.has(name)) at = el;
  }
}

function openPage(html, opts) {
  opts = opts || {};
  const doc = new Node(null, 9);
  doc.createElement = (n) => new Element(doc, n.toLowerCase());
  doc.createElementNS = (ns, n) => new Element(doc, n, ns);
  doc.createTextNode = (s) => { const n = new Node(doc, 3); n.nodeValue = String(s); return n; };
  doc.createDocumentFragment = () => new Node(doc, 11);
  // the first in the document, as a browser answers; kept as long as it is still attached
  const ids = new Map();
  doc.getElementById = (id) => {
    const known = ids.get(id);
    if (known && known.id === id && doc.contains(known)) return known;
    const found = doc.querySelector('[id="' + id.replace(/["\\]/g, "\\$&") + '"]');
    if (found) ids.set(id, found);
    return found;
  };
  doc.documentElement = doc.createElement("html");
  doc.head = doc.createElement("head");
  doc.body = doc.createElement("body");
  doc.appendChild(doc.documentElement);
  doc.documentElement.append(doc.head, doc.body);
  doc.activeElement = doc.body;
  doc.title = "";
  parseInto(doc, doc.body, html.slice(html.indexOf("<body>") + 6, html.lastIndexOf("</body>")));

  let timers = [], n = 0;
  const later = (fn) => { timers.push({ id: ++n, fn }); return n; };
  const never = (id) => { timers = timers.filter((x) => x.id !== id); };
  const store = new Map(Object.entries(opts.storage || {}));
  const win = new Target();
  const url = { hash: opts.hash || "", search: opts.search || "", protocol: "file:", pathname: "/map/index.html", get href() { return "file:///map/index.html" + this.search + this.hash; } };
  const setHash = (_s, _t, h) => { if (typeof h === "string") url.hash = h; };
  Object.assign(win, {
    document: doc, location: url, history: { pushState: setHash, replaceState: setHash },
    localStorage: { getItem: (k) => store.has(k) ? store.get(k) : null, setItem: (k, v) => store.set(k, String(v)), removeItem: (k) => store.delete(k) },
    navigator: { language: "en", languages: ["en"] }, CSS: { escape: (s) => String(s).replace(/[^\w-]/g, "\\$&") },
    setTimeout: later, clearTimeout: never, requestAnimationFrame: later, cancelAnimationFrame: never, setInterval: () => 0, clearInterval() {},
    matchMedia: () => ({ matches: true, addEventListener() {} }), getComputedStyle: () => ({ getPropertyValue: () => "" }),
    innerWidth: 1400, innerHeight: 900, scrollTo() {}, getSelection: () => null, fetch: () => new Promise(() => {}), URLSearchParams, URL, btoa, console,
  });
  win.addEventListener = Target.prototype.addEventListener;
  win.window = win.self = win.parent = win.top = win;
  doc.defaultView = win;

  const script = doc.body.children.filter((e) => e.localName === "script" && !e.hasAttribute("type"));
  vm.createContext(win);
  for (const s of script) vm.runInContext(s.textContent, win, { filename: "page.js" });
  const page = {
    document: doc, window: win,
    flush() { for (let i = 0; timers.length && i < 1000; i++) timers.shift().fn(); },
    go(hash) { url.hash = hash; win._fire({ type: "popstate", state: null }, null); win._fire({ type: "hashchange" }, null); page.flush(); },
  };
  page.flush();
  return page;
}

module.exports = { openPage };
