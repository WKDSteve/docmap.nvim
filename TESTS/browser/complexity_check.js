// TESTS/browser/complexity_check.js — what the Complexity tab shows of functions nobody measured.
//
//   node complexity_check.js <mixed.html> <python.html>    prints a JSON list of [name, passed, detail]
//
// Runs the whole page script on the stand-in of page_dom.js. `mixed` has two Lua functions (4 and 1) and a branching
// Python one, `python` only the latter.

"use strict";
const fs = require("fs");
const { openPage } = require("./page_dom.js");

const results = [];
const check = (name, got, want) => {
  const a = JSON.stringify(got), b = JSON.stringify(want);
  results.push([name, a === b, a === b ? "" : a + " instead of " + b]);
};
const open = (file) => openPage(fs.readFileSync(file, "utf8"), { hash: "#tab=analysis&atool=complexity" });
const button = (page) => page.document.querySelectorAll("#antoggle .anview-btn").filter((b) => b.dataset.atool === "complexity")[0];
const says = (page) => page.document.getElementById("anbody").textContent;

const mixed = open(process.argv[2]);
const cells = mixed.document.querySelectorAll("#anbody .anrow").map((r) => r.children[2].textContent);
check("only what was measured has a row", cells, ["4", "1"]);
check("the rest is counted", /1 more function has no value/.test(says(mixed)), true);
check("the tab is there", button(mixed).style.display || "", "");

const marks = ["src/app.lua#M.branchy", "src/tool.py#branchy"].map(encodeURIComponent).join(",");
const compared = openPage(fs.readFileSync(process.argv[2], "utf8"), { hash: "#tab=compare&marks=" + marks });
const row = compared.document.querySelectorAll("#cmpbody tr").filter((r) => /^Complexity/.test(r.textContent))[0];
check("the comparison says it too", row && row.children.slice(1).map((c) => c.textContent), ["4", "not measured"]);

const python = open(process.argv[3]);
check("no row without a measure", python.document.querySelectorAll("#anbody .anrow").length, 0);
check("a link to it says why", /^Not shown here: complexity is measured for Lua/.test(says(python)), true);
check("the tab is hidden", button(python).style.display, "none");

process.stdout.write(JSON.stringify(results));
