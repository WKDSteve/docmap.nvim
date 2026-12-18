// TESTS/browser/markup_corpus.js -- the texts the markup reader of the page (slice 01b_markup) is tried on.
//
// Two lists and a generator, used by markup_check.js (and through it by TESTS/markup_reader_spec.lua):
//
//   * `hostile`: the special cases of the task: entities with and without `;`, mis-nesting, attributes without
//     quotes, `<` in a text, CDATA, comments (in a text and in an attribute), the raw-text elements of the HTML
//     parser, URL schemes written around the filter, SVG that points a link or an animation at a script URL.
//   * `fuzz(seed, n)`: `n` fragments composed from the pieces below with a seeded generator. The seed is part of
//     every case name, so a failure says how to make it again.
//
// A case is `{ name, html, host }`: `host` is `"div"` (the HTML default) or `"svg"` (the page sets text into `<g>`
// and `<text>` of its diagrams, `markupNodes` takes the namespace of the element it is meant for).
"use strict";

const hostile = [
  // character references: the page writes `&amp; &lt; &gt; &quot; &#NN; &#xHH;` and a few names
  "a &amp; b &lt;i&gt; &gt; &quot;q&quot; &#43; &#x2B; &#x2b; &nbsp; &times; &mdash; &hellip;",
  "&amp &lt &gt &quot x", // no `;`: the HTML parser reads these, the reader may not
  "&copy; &reg; &eacute; &notanentity; &AMP; &LT;", // names the reader does not know
  "&#0; &#x0; &#xD800; &#x110000; &#99999999999; &#; &#x; &#xZ;",
  "&#60;script&#62;alert(1)&#60;/script&#62;",
  "&#x3c;img src=x onerror=alert(1)&#x3e;",
  "&lt;script&gt;alert(1)&lt;/script&gt;",
  "&&amp;&amp;;&;",
  // mis-nesting and implied end tags
  "<b><i>x</b>y</i>",
  "<p>one<p>two<div>three</div>",
  "<ul><li>a<li>b<ul><li>c</ul></ul>",
  "<table><tr><td>a<td>b<tr><td>c</table>",
  "<table><tbody><tr><th>h<td>d</tr></tbody></table>",
  "<table><td>x</table>",
  "<select><option>a<option>b</select>",
  "<div><span></div></span>",
  "</div></p></b>",
  "<a><a>nested</a></a>",
  "<div><table><div>in</div></table></div>",
  // attributes: unquoted, odd separators, repeated, in single quotes, with `>` and `<` inside
  "<a href=x/y title=a>b</a>",
  "<div class=a class=b data-x='1' data-x=\"2\">x</div>",
  '<div title="a>b" data-n=\'<i>\'>t</div>',
  "<div  \n class\n=\n'x'\t>t</div>",
  "<input disabled value=x/>",
  "<a href=x/>t</a>",
  "<img/src=x/onerror=alert(1)>",
  "<div/class=x>t</div>",
  "<div class=\"a\"id=\"b\">t</div>",
  "<div =x>t</div>",
  "<div 1a=b>t</div>",
  // `<` in a text, and tags that are not
  "a < b and c <d and 1<2 and <3 and <<b>x</b>",
  "<",
  "<>",
  "</>",
  "<b <i>>x",
  "<b",
  "<b class=\"unclosed>x",
  "x <!-- never closed",
  // comments and CDATA
  "a<!-- c -->b<!---->c<!-- -- -->d",
  "<!-->x",
  "<!--->x",
  "<!--x--!>y",
  "<![CDATA[ <b>x</b> ]]>after",
  "<svg><![CDATA[ <b>x</b> ]]></svg>",
  '<a title="<!-- x -->">y</a>',
  '<a title="--><img src=x onerror=alert(1)>">y</a>',
  "<!DOCTYPE html><b>x</b>",
  "<?php echo 1 ?><b>x</b>",
  // elements the reader never builds, with the content that follows them
  "<script>alert(1)</script>x",
  "<SCRIPT >alert(1)</ScRiPt >x",
  "<script>alert(1)",
  "<script/src=x>y",
  "<style>x{}</style>y",
  "<iframe src=x></iframe>y",
  '<iframe srcdoc="<script>alert(1)</script>"></iframe>',
  "<object data=x></object><embed src=x><link rel=x href=y><meta http-equiv=refresh content=0><base href=x>",
  "<noscript><p title=\"</noscript><img src=x onerror=alert(1)>\"></noscript>",
  "<template><script>x</script></template>",
  "<textarea><script>x</script></textarea>",
  "<title><b>x</b></title>",
  "<xmp><b>x</b></xmp>",
  "<plaintext><b>x</b>",
  "<math><mi xlink:href=javascript:alert(1)>x</mi></math>",
  // attributes that run or navigate
  "<img src=x onerror=alert(1)>",
  "<img src=x ONERROR=alert(1) OnLoad=2>",
  "<div onclick=alert(1) onmouseover='x' on=1 o=2>t</div>",
  '<a href="javascript:alert(1)">x</a>',
  '<a href=" \tjava\nscript:alert(1)">x</a>',
  '<a href="java&#x09;script:alert(1)">x</a>',
  '<a href="java&Tab;script:alert(1)">x</a>',
  '<a href="&#106;avascript:alert(1)">x</a>',
  '<a href="&#x6A;avascript:alert(1)">x</a>',
  '<a href="\u0001javascript:alert(1)">x</a>',
  '<a href="JaVaScRiPt:alert(1)">x</a>',
  '<a href="vbscript:x">x</a>',
  '<a href="data:text/html,<script>alert(1)</script>">x</a>',
  '<a href="data:image/svg+xml,<svg onload=alert(1)>">x</a>',
  '<form action="javascript:alert(1)"><button formaction="javascript:alert(2)">b</button></form>',
  '<object data="javascript:alert(1)"></object>',
  '<video poster="javascript:alert(1)"></video>',
  '<div srcdoc="x" SRCDOC="y">t</div>',
  // SVG: a link or an animation that points at a script URL, namespaces, foreign content
  { host: "svg", html: '<g><text x="1" y="2">t &amp; u</text><rect width="1" height="2"/></g>' },
  { host: "svg", html: "<text>a &lt; b</text><tspan>x</tspan>" },
  '<svg><a xlink:href="javascript:alert(1)"><text>x</text></a></svg>',
  '<svg><a href="javascript:alert(1)"><text>x</text></a></svg>',
  '<svg><a><animate attributeName="href" values="javascript:alert(1)"/><text>x</text></a></svg>',
  '<svg><a><set attributeName="href" to="javascript:alert(1)"/><text>x</text></a></svg>',
  "<svg><script>alert(1)</script><style>x{}</style></svg>",
  "<svg><foreignObject><div onclick=x>t</div><script>x</script></foreignObject></svg>",
  "<svg><foreignobject><p>x</p></foreignobject></svg>",
  "<svg><use href=\"data:image/svg+xml,x#a\"/></svg>",
  '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><g/></svg>',
  "<svg><xml:x/><a:b:c/></svg>",
  "<svg><circle r=1/><circle r=2></circle></svg>",
  "<svg><desc><b>x</b></desc></svg>",
  "<svg><b>html in svg</b></svg>",
  "<svg><p>x</p><div>y</div></svg>z<b>after</b>",
  // names the DOM refuses
  "<a:b c:d=1 xml:lang=en xmlns:x=y>t</a:b>",
  "<a-b>custom</a-b>",
  "<x:y:z>t</x:y:z>",
];

// The pieces the generator composes. Hostile on purpose, and also the ordinary ones the page writes.
const TAGS = [
  "div", "span", "b", "i", "p", "li", "ul", "ol", "table", "thead", "tbody", "tr", "td", "th", "a", "svg", "g",
  "text", "rect", "foreignObject", "select", "option", "code", "pre", "button", "textarea", "title", "math",
  "noscript", "template", "script", "style", "iframe", "object", "form", "h3", "details", "section",
];
const VOIDS = ["br", "hr", "img", "input", "meta", "link", "wbr", "area", "col", "embed", "base", "source"];
const ATTRS = [
  'class="x y"', "class=z", "id=a/b", "data-k='v'", 'title="a>b"', "title='<i>'", "disabled", 'style="a:b"',
  "onclick=alert(1)", "OnError=x", 'href="javascript:alert(1)"', "href=\"  java\tscript:x\"", "href=/ok",
  'src="data:text/html,x"', 'srcdoc="<b>"', 'xlink:href="javascript:1"', "xml:lang=en", "a:b:c=1", "=bad", "x=",
  'formaction="vbscript:x"', "d=M0,0L1,1", 'values="javascript:x"',
];
const TEXTS = [
  "hello", "a < b", "1<2", "<3", "<", ">", "</", "&", ";", "&amp;", "&amp", "&lt;script&gt;", "&#x3c;", "&#60;",
  "&nbsp;", "&copy;", "&#0;", "&#xD800;", "&bogus;", "<![CDATA[x]]>", "<!-- c -->", "<!--", "-->", "<!>", "<?x?>",
  "'", '"', "\u0000", "\u2028", "\ud83d\ude00", "\n\t ",
];

// A small seeded generator (mulberry32): the same seed makes the same fragments on every machine.
function rng(seed) {
  let a = seed >>> 0;
  return function () {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function fuzz(seed, n) {
  const out = [];
  const next = rng(seed);
  const pick = (list) => list[Math.floor(next() * list.length)];
  for (let i = 0; i < n; i++) {
    const parts = [];
    const len = 1 + Math.floor(next() * 12);
    const open = [];
    for (let k = 0; k < len; k++) {
      const r = next();
      if (r < 0.28) {
        const tag = pick(TAGS);
        const attrs = [];
        for (let a = Math.floor(next() * 3); a > 0; a--) attrs.push(pick(ATTRS));
        const sep = next() < 0.1 ? "\n" : " ";
        const slash = next() < 0.06 ? "/" : "";
        parts.push("<" + tag + (attrs.length ? sep + attrs.join(sep) : "") + slash + ">");
        if (!slash) open.push(tag);
      } else if (r < 0.4) {
        // an end tag: the matching one, or a stranger
        parts.push("</" + (open.length && next() < 0.7 ? open.pop() : pick(TAGS)) + (next() < 0.1 ? " " : "") + ">");
      } else if (r < 0.47) {
        const tag = pick(VOIDS);
        parts.push("<" + tag + (next() < 0.5 ? " " + pick(ATTRS) : "") + (next() < 0.3 ? "/" : "") + ">");
      } else {
        parts.push(pick(TEXTS));
      }
    }
    out.push({
      name: "fuzz seed=" + seed + " #" + i,
      html: parts.join(next() < 0.15 ? " " : ""),
      host: next() < 0.2 ? "svg" : "div",
    });
  }
  return out;
}

// What the reader must build for markup that relies on the end tags the HTML parser implies, written out as the
// trees the HTML parser builds (the browser half checks the same texts against the parser itself, see
// `hostile`). Each case is `{ name, html, host, expect }`; the trees are what markup_check.js serialises:
// a text is a string, an element `{ t, a: [[name, value]...], c: [...] }`, `t` is `svg:...` in SVG.
const el = (t, c, a) => ({ t, a: a || [], c: c || [] });
const structure = [
  { name: "p closes p", html: "<p>a<p>b", expect: [el("p", ["a"]), el("p", ["b"])] },
  { name: "div closes p", html: "<p>one<div>two</div>", expect: [el("p", ["one"]), el("div", ["two"])] },
  {
    name: "li closes li, not across a nested list",
    html: "<ul><li>a<li>b<ul><li>c</ul></ul>",
    expect: [el("ul", [el("li", ["a"]), el("li", ["b", el("ul", [el("li", ["c"])])])])],
  },
  {
    name: "tr gets a tbody, td and tr close their own",
    html: "<table><tr><td>a<td>b<tr><td>c</table>",
    expect: [
      el("table", [el("tbody", [el("tr", [el("td", ["a"]), el("td", ["b"])]), el("tr", [el("td", ["c"])])])]),
    ],
  },
  {
    name: "option closes option",
    html: "<select><option>a<option>b</select>",
    expect: [el("select", [el("option", ["a"]), el("option", ["b"])])],
  },
  {
    name: "the first of two attributes of a name wins",
    html: "<div class=a class=b data-x='1' DATA-X=\"2\">x</div>",
    expect: [el("div", ["x"], [["class", "a"], ["data-x", "1"]])],
  },
  {
    name: "a refused first attribute still wins over a later one",
    html: '<a href="javascript:x" href="/ok">t</a>',
    expect: [el("a", ["t"])],
  },
  {
    name: "a name the DOM refuses is no element, its neighbours stay",
    html: "<svg><xml:x/><g/></svg>",
    expect: [el("svg:svg", [el("svg:g")])],
  },
];

module.exports = {
  structure,
  hostile: hostile.map((h, i) => {
    const c = typeof h === "string" ? { html: h, host: "div" } : h;
    return { name: "hostile #" + i, html: c.html, host: c.host };
  }),
  fuzz,
};
