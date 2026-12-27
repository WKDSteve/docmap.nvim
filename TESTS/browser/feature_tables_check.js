// TESTS/browser/feature_tables_check.js — what the Features tab makes of the tables in docs/FEATURES/.
//
//   node feature_tables_check.js <page.html>    prints a JSON list of [name, passed, detail]
//
// Runs the whole page script on the stand-in of page_dom.js. The folder README of the fixture has one `## <case>` per
// expectation below; a promoted feature (`Tab: true`) carries one table in its body.

"use strict";
const fs = require("fs");
const { openPage } = require("./page_dom.js");

const html = fs.readFileSync(process.argv[2], "utf8");
const results = [];
const check = (name, got, want) => results.push([name, got === want, got === want ? "" : got + "\n  instead of\n" + want]);

const escape = (s) => s.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]);
function ser(node) {
  if (node.nodeType === 3) return escape(node.textContent);
  const attrs = [...node.attrs].map(([k, v]) => " " + k + '="' + v + '"').join("");
  return "<" + node.localName + attrs + ">" + node.childNodes.map(ser).join("") + "</" + node.localName + ">";
}

// A table as the page writes it: `head` and `rows` hold the inner markup of the cells, `align` the class per column.
function table(name, head, rows, align) {
  const cls = (c) => (align && align[c] ? ' class="' + align[c] + '"' : "");
  const row = (cells, tag, attr) => "<tr>" + cells.map((x, c) => "<" + tag + attr + cls(c) + ">" + x + "</" + tag + ">").join("") + "</tr>";
  return '<div class="md-table" role="region" tabindex="0" aria-label="' + name + '"><table><thead>' + row(head, "th", ' scope="col"') +
    "</thead>" + (rows.length ? "<tbody>" + rows.map((r) => row(r, "td", "")).join("") + "</tbody>" : "") + "</table></div>";
}
const link = (url, text) => '<a href="' + url + '" target="_blank" rel="noopener">' + text + "</a>";

const want = {
  "links, code and emphasis": table("Page, What it covers", ["Page", "What it covers"], [
    [link("COMMAND.md", "COMMAND.md"), "The <code>:File</code> command, <strong>one</strong> verb"],
    ["plain", "text"],
  ]),
  "alignment": table("a, b, c, d", ["a", "b", "c", "d"], [["1", "2", "3", "4"]], ["", "", "md-center", "md-right"]),
  "pipes in cells": table("a, b", ["a", "b"], [["x | y", "<code>p|q</code>"], ["<code>r|s</code>", "t"], ["a ` b", "c"]]),
  "no outer pipes": table("a, b", ["a", "b"], [["1", "2"]]),
  "uneven rows": table("a, b", ["a", "b"], [["1", ""], ["1", "2"], ["", "2"]]),
  "header only": table("a, b", ["a", "b"], []),
  "one column": table("a", ["a"], [["1"]]),
  "escaped": table('<b>, "q"', ["&lt;b&gt;", '"q"'], [["&lt;script&gt;x&lt;/script&gt;", "a &amp; b"]]),
  "between text": "<p>before it</p>" + table("a, b", ["a", "b"], [["1", "2"]]) + "<ul><li>item</li></ul><p>after</p>",
  "fenced": '<pre class="fence">| a | b |\n|---|---|\n| 1 | 2 |</pre>',
  "pipes without a delimiter row": "<p>a | b c | d</p>",
  "a delimiter row that does not fit": "<p>| a | b | |---| | 1 | 2 |</p>",
  "a rule under a line with a pipe": "<p>a | b ---</p>",
  "other Markdown": "<p>one two</p><ul><li>x</li><li><code>y</code></li></ul><p><em>z</em></p>",
  "link targets": "<p>" + [link("https://x.y/z", "a"), link("//x.y", "b"), link("../d.md#e", "c"), link("#g", "f"), link("mailto:i@j.k", "h")].join(" ") +
    "</p><p>l m n o q</p>",
};

const page = openPage(html, { hash: "#tab=features" });
const got = {};
let current = null;
for (const el of page.document.querySelector(".feat-intro").children) {
  if (el.localName === "h5") got[(current = el.textContent)] = "";
  else if (current) got[current] += ser(el);
}
for (const name of Object.keys(want)) check(name, got[name], want[name]);
check("every case of the fixture is checked", Object.keys(got).join(), Object.keys(want).join());

const markup = (el) => (el ? el.children.map(ser).join("") : "not there");
check("the intro of a theme file", markup(page.document.querySelector(".feat-fileintro")),
  "<p>Intro.</p>" + table("i, j", ["i", "j"], [["1", "2"]]));
check("a card ends before its table", page.document.querySelector(".feat-summary").textContent, "In short:");
check("... and links to its file", page.document.querySelector(".feat-card .feat-src").textContent, "docs/FEATURES/CORE.md:9");

const promoted = openPage(html, { hash: "#tab=feature-promoted" }).document.querySelector(".feat-tab-body");
check("the body of a promoted feature", markup(promoted),
  "<p>Text.</p>" + table("k, v", ["k", "v"], [["1", "<code>2</code>"]]));

process.stdout.write(JSON.stringify(results));
