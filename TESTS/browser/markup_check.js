// TESTS/browser/markup_check.js -- the markup reader of the page (slice 01b_markup, `markupNodes`) against the
// parser of the browser.
//
// The reader turns the page's own fixed markup strings into nodes, so that the page never hands a string to
// `innerHTML` (Trusted Types). A reader of one's own is an attack surface: where it differs from the HTML parser, a
// text the page meant as a text can become something else. This tries it on three kinds of input
// (markup_corpus.js: the special cases of the task, a seeded fuzzer) and, in a browser, on the fragments the page
// itself builds while every tab of a rendered fixture is opened.
//
//   node markup_check.js --reader=<reader.js> [--seed=N] [--n=N]                       the safety half, in node
//   node markup_check.js --reader=<reader.js> --browser [--pages=<page.html>,...]      and the differential half
//   node markup_check.js --reader=<reader.js> --structure       the trees the reader must build for implied end tags
//
// `<reader.js>` is the body of a function of `document` that returns `{ markupNodes }` (the spec writes it from the
// slice). Two things are checked:
//
//   SAFETY (every input, with or without a browser): the tree the reader builds has no `script`, `style`, `iframe`,
//   `object`, `embed`, `link`, `meta`, `base`, `applet` or `noscript`, no `on...` or `srcdoc` attribute and no
//   `javascript:`, `vbscript:` or `data:text/html` URL in a URL attribute. A single hit fails the run.
//
//   DIFFERENCE (browser): the same text parsed natively (`innerHTML` of a host of the same namespace, in a page
//   without a policy), then cleared of what the reader refuses to build (the same rules, written again here from
//   the reader's own list of what it never builds), must give the same tree: tag, namespace, sorted attributes,
//   text. A page fragment that differs fails the run (`strict`); a text of the corpus or of the fuzzer that differs
//   is reported (`deviations`, the first ones in full) and does not fail it: those are where the reader reads less
//   or other than the HTML parser on markup the page never writes, which is for the review to weigh.
//
// exit 0: clean, 1: a safety hit, a strict difference or a reader that throws on a page fragment,
//         77: no browser here (a reported skip of the browser half; the safety half has run), 2: bad usage.
"use strict";
const fs = require("fs");
const path = require("path");
const corpus = require("./markup_corpus.js");

// ── The analysis. One self-contained function: it is serialised into the browser page as it is, and called in
// node against a stand-in `document`. It reads `document` from the global scope.
function analyse(readerSrc, cases, useNative) {
  const SVG_NS = "http://www.w3.org/2000/svg";
  const HTML_NS = "http://www.w3.org/1999/xhtml";
  const UNSAFE = ["script", "style", "iframe", "frame", "frameset", "object", "embed", "link", "meta", "base", "applet", "noscript"];
  const URL_ATTRS = ["href", "src", "xlink:href", "action", "formaction", "data", "poster"];

  function attrUnsafe(name, value) {
    const n = name.toLowerCase();
    if (n.startsWith("on") || n === "srcdoc") return true;
    if (URL_ATTRS.indexOf(n) >= 0) {
      const probe = value.replace(/[\u0000-\u0020\u007f-\u009f]/g, "").toLowerCase();
      if (/^(javascript|vbscript|data:text\/html)/.test(probe)) return true;
    }
    return false;
  }
  // an SVG animation that sets a link target builds a script URL at run time: the reader builds none
  const ANIMATE = ["animate", "set", "animatetransform", "animatemotion"];
  function animatesUrl(it) {
    if (it.t.slice(0, 4) !== "svg:" || ANIMATE.indexOf(it.t.slice(4).toLowerCase()) < 0) return false;
    return it.a.some((p) => p[0].toLowerCase() === "attributename" && URL_ATTRS.indexOf(p[1].replace(/[\u0000-\u0020\u007f-\u009f]/g, "").toLowerCase()) >= 0);
  }
  function tagName(c) {
    const ns = c.namespaceURI;
    return (ns === SVG_NS ? "svg:" : ns === HTML_NS || !ns ? "" : "ns:") + c.localName;
  }
  function attrsOf(c) {
    const list = c.attrs ? Array.from(c.attrs) : Array.from(c.attributes, (a) => [a.name, a.value]);
    return list.sort((x, y) => (x[0] < y[0] ? -1 : x[0] > y[0] ? 1 : 0));
  }
  function ser(node) {
    const out = [];
    for (const c of node.childNodes) {
      if (c.nodeType === 3) {
        if (typeof out[out.length - 1] === "string") out[out.length - 1] += c.data;
        else out.push(c.data);
      } else if (c.nodeType === 1) {
        out.push({ t: tagName(c), a: attrsOf(c), c: ser(c) });
      }
    }
    return out;
  }
  // the native tree without what the reader never builds, text merged again
  function clean(items) {
    const out = [];
    for (const it of items) {
      if (typeof it === "string") {
        if (typeof out[out.length - 1] === "string") out[out.length - 1] += it;
        else out.push(it);
      } else {
        if (UNSAFE.indexOf(it.t.replace(/^svg:/, "").toLowerCase()) >= 0 || animatesUrl(it)) continue;
        out.push({ t: it.t, a: it.a.filter((p) => !attrUnsafe(p[0], p[1])), c: clean(it.c) });
      }
    }
    return out;
  }
  function unsafeIn(items, where, found) {
    for (const it of items) {
      if (typeof it === "string") continue;
      if (UNSAFE.indexOf(it.t.replace(/^svg:/, "").toLowerCase()) >= 0) found.push(where + "<" + it.t + ">");
      if (animatesUrl(it)) found.push(where + "<" + it.t + " animates a URL attribute>");
      for (const p of it.a) if (attrUnsafe(p[0], p[1])) found.push(where + "<" + it.t + " " + p[0] + "=" + p[1] + ">");
      unsafeIn(it.c, where + "<" + it.t + ">", found);
    }
    return found;
  }

  // Everything is built and parsed in a document of its own that has no browsing context: nothing in it loads, and
  // no handler of a hostile text runs (an `<img onerror>` parsed in the live document would). node's stand-in has
  // no `implementation` and is inert anyway.
  const doc = document.implementation && document.implementation.createHTMLDocument ? document.implementation.createHTMLDocument("") : document;
  const reader = new Function("document", readerSrc)(doc);
  const out = [];
  for (const c of cases) {
    const r = { name: c.name, html: c.html, host: c.host, strict: !!c.strict, unsafe: [], threw: null, equal: null };
    let tree = null;
    try {
      const host = c.host === "svg" ? doc.createElementNS(SVG_NS, "g") : doc.createElement("div");
      tree = ser(reader.markupNodes(c.html, host));
    } catch (e) {
      r.threw = String((e && e.message) || e);
    }
    if (tree) {
      r.unsafe = unsafeIn(tree, "", []);
      if (c.expect !== undefined) {
        r.expectOk = JSON.stringify(tree) === JSON.stringify(c.expect);
        if (!r.expectOk) r.reader = tree;
      }
      if (useNative) {
        const nh = c.host === "svg" ? doc.createElementNS(SVG_NS, "g") : doc.createElement("div");
        nh.innerHTML = c.html;
        const native = clean(ser(nh));
        r.equal = JSON.stringify(native) === JSON.stringify(tree);
        if (!r.equal) {
          r.reader = tree;
          r.native = native;
        }
      }
    }
    out.push(r);
  }
  return out;
}

// ── A stand-in `document` for node: the part of the DOM the reader uses, with the name checks the DOM makes.
function fakeDocument() {
  const SVG_NS = "http://www.w3.org/2000/svg";
  const HTML_NS = "http://www.w3.org/1999/xhtml";
  const NAME = /^[A-Za-z_:][-A-Za-z0-9_:.]*$/;
  const base = (nodeType, props) =>
    Object.assign(
      {
        nodeType,
        childNodes: [],
        appendChild(n) {
          this.childNodes.push(n);
          return n;
        },
      },
      props,
    );
  const element = (ns, local) =>
    base(1, {
      namespaceURI: ns,
      localName: local,
      attrs: new Map(),
      setAttribute(k, v) {
        if (!NAME.test(k)) throw new Error("InvalidCharacterError: " + k);
        this.attrs.set(ns === HTML_NS ? k.toLowerCase() : k, String(v));
      },
    });
  return {
    createDocumentFragment: () => base(11, {}),
    createElement(name) {
      if (!NAME.test(name)) throw new Error("InvalidCharacterError: " + name);
      return element(HTML_NS, name.toLowerCase());
    },
    createElementNS(ns, qname) {
      const parts = qname.split(":");
      if (!NAME.test(qname) || parts.length > 2 || parts.indexOf("") >= 0) throw new Error("InvalidCharacterError: " + qname);
      if (parts.length === 2 && (parts[0] === "xml" || parts[0] === "xmlns")) throw new Error("NamespaceError: " + qname);
      return element(ns, parts[parts.length - 1]);
    },
    createTextNode: (data) => base(3, { data: String(data) }),
  };
}

function load() {
  const dirs = [process.env.TESTING_PLAYWRIGHT_DIR, process.cwd(), ""].filter((d) => d !== undefined);
  for (const mod of ["playwright-core", "playwright"]) {
    for (const d of dirs) {
      try {
        return require(d ? require.resolve(mod, { paths: [d] }) : mod);
      } catch (_) {}
    }
  }
  return null;
}

// The fragments the page hands to `markupNodes` while every tab of a rendered page is opened. The page was written
// with a line at the top of `markupNodes` that records `[html, namespace, localName of the host]` in
// `window.__mk` (the spec patches that in).
async function collect(pw, browser, files) {
  const trusted = require("./trusted_types_check.js");
  const found = new Map();
  for (const file of files) {
    const html = fs.readFileSync(file);
    const ctx = await browser.newContext({ viewport: { width: 1400, height: 900 } });
    await ctx.route(trusted.ORIGIN + "/**", (route) =>
      route.fulfill({ status: 200, headers: { "content-type": "text/html; charset=utf-8" }, body: html }),
    );
    await ctx.route((u) => !u.href.startsWith(trusted.ORIGIN), (route) => route.abort());
    const page = await ctx.newPage();
    await page.addInitScript(() => {
      window.__mk = [];
    });
    await trusted.sweep(page, file, undefined, Date.now() + 25000);
    const got = await page.evaluate(() => window.__mk || []).catch(() => []);
    for (const [markup, ns, local] of got) {
      found.set(markup + "\u0000" + ns, {
        name: "page " + path.basename(file) + " #" + found.size,
        html: markup,
        host: ns === "http://www.w3.org/2000/svg" && local !== "foreignObject" ? "svg" : "div",
        strict: true,
      });
    }
    await ctx.close();
  }
  return [...found.values()];
}

function arg(name, fallback) {
  const hit = process.argv.slice(2).find((a) => a.startsWith("--" + name + "="));
  return hit ? hit.slice(name.length + 3) : fallback;
}

async function main() {
  const readerFile = arg("reader");
  if (!readerFile) {
    console.error("usage: node markup_check.js --reader=<reader.js> [--seed=N] [--n=N] [--browser [--pages=a.html,b.html]]");
    process.exit(2);
  }
  const readerSrc = fs.readFileSync(readerFile, "utf8");
  const seed = Number(arg("seed", "20261218"));
  const n = Number(arg("n", "2000"));
  const withBrowser = process.argv.includes("--browser");
  if (process.argv.includes("--structure")) {
    global.document = fakeDocument();
    const got = analyse(readerSrc, corpus.structure.map((c) => Object.assign({ host: "div" }, c)), false);
    const bad = got.filter((r) => r.expectOk !== true || r.unsafe.length > 0 || r.threw !== null);
    console.log(JSON.stringify({ mode: "structure", cases: got.length, failed: bad.map((r) => ({ name: r.name, reader: r.reader, threw: r.threw })) }));
    process.exit(bad.length === 0 ? 0 : 1);
  }
  const pages = (arg("pages", "") || "").split(",").filter(Boolean);
  let cases = corpus.hostile.concat(corpus.fuzz(seed, n));

  let results;
  let skipped = null;
  let pageCases = 0;
  let pw = null;
  let browser = null;
  if (withBrowser) {
    pw = load();
    if (!pw) skipped = "playwright is not installed";
    else {
      try {
        browser = await pw.chromium.launch();
      } catch (e) {
        skipped = "chromium cannot be launched: " + e.message.split("\n")[0];
      }
    }
  }
  if (browser) {
    const fromPages = await collect(pw, browser, pages);
    pageCases = fromPages.length;
    cases = fromPages.concat(cases);
    const page = await browser.newPage();
    await page.goto("about:blank");
    results = await page.evaluate(`(${analyse.toString()})(${JSON.stringify(readerSrc)}, ${JSON.stringify(cases)}, true)`);
    await browser.close();
  } else {
    global.document = fakeDocument();
    results = analyse(readerSrc, cases, false);
  }

  const unsafe = results.filter((r) => r.unsafe.length > 0);
  const throwing = results.filter((r) => r.threw !== null);
  const strict = results.filter((r) => r.strict && (r.equal === false || r.threw !== null));
  const deviations = results.filter((r) => !r.strict && r.equal === false);
  const brief = (r) => ({ name: r.name, html: r.html.slice(0, 200), host: r.host, reader: r.reader, native: r.native, unsafe: r.unsafe, threw: r.threw });
  console.log(
    JSON.stringify({
      mode: browser ? "browser" : "safety",
      skipped,
      cases: results.length,
      pageCases,
      seed,
      unsafe: unsafe.slice(0, 10).map(brief),
      strict: strict.slice(0, 10).map(brief),
      throwing: throwing.length,
      throwSamples: throwing.slice(0, 5).map((r) => ({ name: r.name, html: r.html.slice(0, 120), threw: r.threw })),
      deviations: deviations.length,
      deviationSamples: deviations.slice(0, 25).map(brief),
    }),
  );
  if (unsafe.length > 0 || strict.length > 0) process.exit(1);
  process.exit(withBrowser && skipped ? 77 : 0);
}

module.exports = { analyse, fakeDocument };
if (require.main === module) main();
