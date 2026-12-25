// TESTS/browser/telemetry_sums_check.js — a function with two telemetry keys counts with both, on the served page.
//
//   node telemetry_sums_check.js [--browser] <page.html> <answers.json>    prints a JSON list of [name, passed, detail]
//
// <answers.json> holds what the host answers, by path: `/api/telemetry` (B, the latest), the same with `?snapshot=a`
// (A) and `/api/telemetry/snapshots`. TESTS/page_telemetry_sums_spec.lua makes them with the real route.
// Every case runs on the stand-in of page_dom.js, or with --browser in chromium through playwright; exit 77 when that
// is not here (a reported skip).

"use strict";
const fs = require("fs");
const { openPage } = require("./page_dom.js");

const args = process.argv.slice(2).filter((a) => a !== "--browser");
const inBrowser = args.length < process.argv.length - 2;
const html = fs.readFileSync(args[0], "utf8");
const answers = JSON.parse(fs.readFileSync(args[1], "utf8"));
const ORIGIN = "http://docmap.test";

const FILE = "lua/app/text.lua";
const TRIM = FILE + "#M.trim"; // two keys; only one of them in A
const PLAIN = FILE + "#M.plain"; // one key
const GONE = FILE + "#M.gone"; // only in A
const FRESH = FILE + "#M.fresh"; // only in B
const TABLE = "#tab=analysis&atool=telemetry";
const COMPARE = TABLE + "&tsnap=a&tsnapb=latest";
const DETAIL = "#tab=tree&id=" + encodeURIComponent(FILE) + "&fn=" + encodeURIComponent(TRIM);

// An engine from before `functions`.
function older(all) {
  const out = JSON.parse(JSON.stringify(all));
  for (const path of Object.keys(out)) delete out[path].functions;
  return out;
}

// What the page shows. Runs in the page, so it uses nothing from outside.
function look(document) {
  const texts = (list) => Array.from(list).map((e) => e.textContent);
  const runtime = {};
  for (const block of Array.from(document.querySelectorAll("#detail .fn[data-fn]"))) {
    const rt = block.querySelector(".fn-rt");
    if (rt) runtime[block.getAttribute("data-fn")] = rt.textContent;
  }
  return {
    rows: Array.from(document.querySelectorAll("#anbody .anrow")).map((r) => texts(r.children)),
    head: texts(document.querySelectorAll("#anbody .nsub")).join(" "),
    runtime,
  };
}
const arrived = (seen) => seen.rows.length > 0 || Object.keys(seen.runtime).length > 0;

async function onStandIn(hash, all) {
  const page = openPage(html);
  page.window.location.protocol = "http:";
  page.window.fetch = (url) =>
    all[url] ? Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve(all[url]) }) : Promise.reject(new Error("no route " + url));
  page.go(hash);
  for (let i = 0; i < 50 && !arrived(look(page.document)); i++) {
    await new Promise((done) => setImmediate(done));
    page.flush();
  }
  return look(page.document);
}

let browser;
async function onBrowser(hash, all) {
  const context = await browser.newContext({ viewport: { width: 1400, height: 900 } });
  await context.route("**/*", (route) => {
    const url = new URL(route.request().url());
    if (url.origin !== ORIGIN) return route.abort();
    if (url.pathname === "/") return route.fulfill({ status: 200, contentType: "text/html; charset=utf-8", body: html });
    const answer = all[url.pathname + url.search];
    return answer ? route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(answer) }) : route.fulfill({ status: 404, body: "" });
  });
  const page = await context.newPage();
  await page.goto(ORIGIN + "/" + hash);
  await page.waitForSelector("#anbody .anrow, #detail .fn-rt", { state: "attached", timeout: 10000 }).catch(() => {});
  const seen = await page.evaluate("(" + look + ")(document)");
  await context.close();
  return seen;
}

function launch() {
  const dirs = [process.env.TESTING_PLAYWRIGHT_DIR, process.cwd(), ""].filter((d) => d !== undefined);
  for (const mod of ["playwright-core", "playwright"]) {
    for (const d of dirs) {
      let pw;
      try { pw = require(d ? require.resolve(mod, { paths: [d] }) : mod); } catch (_) { continue; }
      return pw.chromium.launch();
    }
  }
  return Promise.reject(new Error("playwright is not installed"));
}

const same = (got, want) => JSON.stringify(got) === JSON.stringify(want) ? "" : JSON.stringify(got) + " instead of " + JSON.stringify(want);
const of = (seen, key) => seen.rows.filter((r) => r[0] === key).map((r) => r.slice(1));

const cases = [
  ["A/B: a function with two keys, one of them missing in A, changed by the difference of the sums", async (open) =>
    same(of(await open(COMPARE, answers), TRIM), [["10", "42", "+32"]])],
  ["A/B: a function that only A or only B has counts 0 on the other side", async (open) => {
    const seen = await open(COMPARE, answers);
    return same([of(seen, GONE), of(seen, FRESH), of(seen, PLAIN)], [[["4", "0", "-4"]], [["0", "3", "+3"]], [["5", "7", "+2"]]]);
  }],
  ["the detail of the function shows the calls of both keys", async (open) => {
    const text = (await open(DETAIL, answers)).runtime[TRIM] || "";
    return text.includes("42 calls, 9 in the last week") ? "" : "it says: " + text;
  }],
  ["the table has one row per function, and its head counts those", async (open) => {
    const seen = await open(TABLE, answers);
    return same([seen.rows.map((r) => r.slice(0, 2)), /^\d+ functions/.test(seen.head) && parseInt(seen.head, 10)],
      [[[TRIM, "42"], [PLAIN, "7"], [FRESH, "3"]], 3]);
  }],
  ["an engine without `functions`: the rows it has are shown, as before", async (open) => {
    const all = older(answers), rows = all["/api/telemetry"].rows;
    const last = String(rows.filter((r) => r.ir_key === TRIM).pop().calls);
    const table = await open(TABLE, all), compare = await open(COMPARE, all), detail = await open(DETAIL, all);
    return same([table.rows.length, of(compare, TRIM)[0][1], (detail.runtime[TRIM] || "").includes(last + " calls")], [rows.length, last, true]);
  }],
];

(async () => {
  let open = onStandIn;
  if (inBrowser) {
    try { browser = await launch(); } catch (e) { console.log(String(e.message).split("\n")[0]); process.exit(77); }
    open = onBrowser;
  }
  const results = [];
  for (const [name, run] of cases) {
    try { const bad = await run(open); results.push([name, !bad, bad]); } catch (e) { results.push([name, false, String(e && e.stack)]); }
  }
  if (browser) await browser.close();
  console.log(JSON.stringify(results));
})();
