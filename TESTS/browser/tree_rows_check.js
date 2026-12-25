// TESTS/browser/tree_rows_check.js — the function rows of the Tree are built when something first shows them.
//
//   node tree_rows_check.js <page.html>    prints a JSON list of [name, passed, detail]
//
// Runs the whole page script on the stand-in of page_dom.js. What a row must be is worked out here from the embedded
// payload, not taken from the page. The page needs nodes of two languages and at
// least two nodes with several functions.

"use strict";
const fs = require("fs");
const { openPage } = require("./page_dom.js");

const html = fs.readFileSync(process.argv[2], "utf8");
const ir = JSON.parse(/<script type="application\/json" id="ir">([\s\S]*?)<\/script>/.exec(html)[1]);
const owners = ir.nodes.filter((n) => (n.functions || []).length);
const total = owners.reduce((sum, n) => sum + n.functions.length, 0);
const key = (n, fn) => n.id + "#" + fn.name;
const link = (id, fn) => "#tab=tree&id=" + encodeURIComponent(id) + (fn ? "&fn=" + encodeURIComponent(fn) : "");

const results = [];
function check(name, run) {
  try { const bad = run(); results.push([name, !bad, bad || ""]); } catch (e) { results.push([name, false, String(e && e.stack)]); }
}

function open(hash) {
  const page = openPage(html, { hash });
  const $$ = (s) => page.document.querySelectorAll(s);
  return Object.assign(page, {
    $$, rows: () => $$("#tree .k-fn"), visible: () => $$("#tree .k-fn").filter((r) => r.offsetParent),
    click(el) { el.click(); page.flush(); },
    press(el, k) { el.fire("keydown", { key: k }); page.flush(); },
    type(text) { const q = page.document.getElementById("q"); q.value = text; q.fire("input"); page.flush(); },
    group(id) {
      const row = $$("#tree .row").find((r) => r.dataset.id === id && !r.dataset.fn);
      const head = row.parentNode.children[1].children.map((c) => c.children[0]).find((c) => c.classList.contains("fnhead"));
      return { row, head, list: head.nextSibling };
    },
  });
}

// Function by function: one row each, in the order of the node, with everything a row carries.
function rowsWrong(n, list) {
  const rows = list.children;
  if (rows.length !== n.functions.length) return n.id + ": " + rows.length + " rows for " + n.functions.length + " functions";
  for (let i = 0; i < rows.length; i++) {
    const fn = n.functions[i], r = rows[i];
    const got = [r.dataset.fn, r.dataset.id, r.classList.contains("row"), r.children.map((c) => c.className).join(), r.children[0].textContent,
      r.children[1].textContent, r.children[2].textContent];
    const want = [key(n, fn), n.id, true, "tw,nm,sm", "", fn.signature, (fn.summary || "").replace(/`/g, "")];
    if (JSON.stringify(got) !== JSON.stringify(want)) return JSON.stringify(got) + " instead of " + JSON.stringify(want);
  }
  return "";
}
const allWrong = (page) => owners.map((n) => rowsWrong(n, page.group(n.id).list)).find(Boolean) || "";

check("the page has two languages and two nodes with several functions", () =>
  owners.filter((n) => n.functions.length > 1).length > 1 && new Set(ir.nodes.map((n) => n.language).filter(Boolean)).size > 1 ? "" : "it has not");

for (const hash of ["", "#tab=tree", link(owners[0].id)]) {
  check("no function row is built at the start (" + (hash.split("&id")[0] || "no address") + (hash.includes("&id") ? ", a node" : "") + ")", () => {
    const page = open(hash);
    const heads = page.$$("#tree .fnhead").length;
    if (heads !== owners.length) return heads + " groups for " + owners.length + " nodes with functions";
    return page.rows().length ? page.rows().length + " rows" : "";
  });
}

check("opening a group builds the rows of that node, function by function, once", () => {
  const page = open("#tab=tree");
  let built = 0;
  for (const n of owners) {
    const g = page.group(n.id);
    page.click(g.head);
    built += n.functions.length;
    const bad = rowsWrong(n, g.list);
    if (bad) return bad;
    if (page.rows().length !== built) return page.rows().length + " rows after " + n.id + ", expected " + built;
    if (page.visible().length !== built) return "a row of an open group is not visible";
    if (g.head.children[0].textContent !== "▾" || g.head.getAttribute("aria-expanded") !== "true") return "the head does not say open";
    page.click(g.head);
    if (g.list.children.some((r) => r.offsetParent)) return "a closed group shows rows";
    page.click(g.head);
    if (page.rows().length !== built) return "opened again, the rows are there twice";
  }
  return "";
});

check("a click on a row selects its function", () => {
  const page = open("#tab=tree");
  const n = owners[owners.length - 1];
  page.click(page.group(n.id).head);
  page.click(page.rows()[0]);
  const want = link(n.id, key(n, n.functions[0]));
  return page.window.location.hash === want && page.$$("#tree .k-fn.sel").length === 1 ? "" : page.window.location.hash + " instead of " + want;
});

check("an address with a function opens its group alone and selects the row", () => {
  for (const n of owners) for (const fn of n.functions) {
    const page = open(link(n.id, key(n, fn)));
    const sel = page.$$("#tree .k-fn.sel");
    if (sel.length !== 1 || sel[0].dataset.fn !== key(n, fn) || !sel[0].offsetParent) return key(n, fn) + ": not selected, or hidden";
    if (page.rows().length !== n.functions.length) return key(n, fn) + ": " + page.rows().length + " rows built";
    const bad = rowsWrong(n, page.group(n.id).list);
    if (bad) return bad;
    if (page.group(n.id).head.children[0].textContent !== "▾") return "the head does not say open";
  }
  return "";
});

check("an address with a function that is none is said, not thrown", () => {
  const page = open("#tab=tree");
  for (const name of ["constructor", owners[0].id + "#gone"]) page.go(link(owners[0].id, name));
  return page.rows().length ? "rows were built" : page.document.getElementById("gone").hidden ? "no notice" : "";
});

check("Expand all shows every function, Collapse none", () => {
  const page = open("#tab=tree");
  page.click(page.document.getElementById("expand"));
  if (page.visible().length !== total) return page.visible().length + " of " + total + " visible";
  const bad = allWrong(page);
  if (bad) return bad;
  page.click(page.document.getElementById("collapse"));
  return page.visible().length ? "Collapse leaves rows" : "";
});

check("the filter finds a function in a group nobody opened", () => {
  for (const n of owners) for (const fn of n.functions) {
    const page = open("#tab=tree");
    const text = fn.signature.toLowerCase();
    page.type(fn.signature);
    const want = owners.flatMap((o) => o.functions.filter((f) => (f.signature + " " + (f.summary || "")).toLowerCase().includes(text)).map((f) => key(o, f))).sort();
    const got = page.visible().map((r) => r.dataset.fn).sort();
    if (JSON.stringify(got) !== JSON.stringify(want)) return fn.signature + ": " + got + " instead of " + want;
    page.type("");
    if (page.visible().length !== total) return "emptied, the filter shows " + page.visible().length + " of " + total;
  }
  return "";
});

check("a group opened under the language filter hides the rows of the other languages", () => {
  const langs = [...new Set(ir.nodes.map((n) => n.language).filter(Boolean))];
  for (const lang of langs) {
    const page = open("#tab=tree");
    page.click(page.$$("#langbar [data-lang]").find((b) => b.dataset.lang === lang));
    if (page.rows().length) return "the language filter built rows";
    for (const n of owners) page.click(page.group(n.id).head);
    const got = page.visible().map((r) => r.dataset.fn).sort();
    // a directory module holds what is below it, so its own language is not the only one that keeps it
    const under = (n) => n.language === lang || (n.children || []).some((id) => under(ir.nodes.find((m) => m.id === id)));
    const want = owners.filter(under).flatMap((n) => n.functions.map((f) => key(n, f))).sort();
    if (JSON.stringify(got) !== JSON.stringify(want)) return lang + ": " + got + " instead of " + want;
    page.click(page.$$("#langbar [data-lang-clear]")[0]);
    if (page.visible().length !== total) return "without the filter " + page.visible().length + " of " + total;
  }
  return "";
});

check("the arrow keys open a group and step into its first function", () => {
  const page = open("#tab=tree");
  const n = owners[0], head = page.group(n.id).head;
  head.focus();
  page.press(head, "ArrowRight");
  if (page.visible().length !== n.functions.length) return "Right does not open the group";
  page.press(head, "ArrowRight");
  const at = page.document.activeElement;
  return at.dataset.fn === key(n, n.functions[0]) ? "" : "the focus is on " + (at.dataset.fn || at.className);
});

check("a change of language leaves the rows and their groups as they are", () => {
  const page = open("#tab=tree");
  page.click(page.group(owners[0].id).head);
  const before = page.group(owners[0].id).head.children[1].textContent;
  page.go(page.window.location.hash + "&lang=de");
  if (page.group(owners[0].id).head.children[1].textContent === before) return "the page did not change its language";
  if (page.rows().length !== owners[0].functions.length) return page.rows().length + " rows";
  for (const n of owners.slice(1)) page.click(page.group(n.id).head);
  return allWrong(page);
});

console.log(JSON.stringify(results));
