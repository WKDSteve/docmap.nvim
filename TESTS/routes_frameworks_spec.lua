-- TESTS/routes_frameworks_spec.lua — file-based routing beyond Next.js, as the Routes view draws it.
--
-- Next.js is TESTS/routes_view_spec.lua. Here, per framework: the recognition in Lua over hand-made trees (no parser
-- needed), what must NOT be read as a route tree, the framework's fixture scanned for real (names are enough, so this
-- needs no parser either), and the boxes of the page in `node` (skipped without `node`).
-- What the names mean is in the frameworks' own documentation, named in `core/route_names.lua`.

return function(H)
  local ok = H.ok
  ---Equal in value, tables included.
  local function eq(actual, expected, msg)
    ok(
      vim.deep_equal(actual, expected),
      ("%s: got %s, expected %s"):format(msg, vim.inspect(actual), vim.inspect(expected))
    )
  end
  local endpoints = require("docmap.core.endpoints")
  local evidence = require("docmap.core.route_evidence")
  local cwd = (vim.fn.getcwd():gsub("\\", "/"))

  ---A map as the scan leaves it: a node for every script, the names of the other files a router may mean beside it.
  ---@param paths string[]
  ---@param imports table<string, string[]>?
  ---@param on_disk table<string, string[]>? The files of a directory outside of the scan, by directory (`""` is the root).
  ---@return Docmap.IR
  local function tree(paths, imports, on_disk)
    local ir = { nodes = {}, order = {}, edges = {}, root = "", meta = {} }
    local unread = {}
    local function add(id, node)
      if not ir.nodes[id] then
        node.id = id
        ir.nodes[id] = node
        ir.order[#ir.order + 1] = id
      end
    end
    for _, path in ipairs(paths) do
      local dir = ""
      for part in path:gmatch("([^/]+)/") do
        dir = dir == "" and part or dir .. "/" .. part
        add(dir, { kind = "namespace", path = dir })
      end
      if path:match("%.[jt]sx?$") then
        add(path, {
          kind = "file",
          path = path,
          source = path,
          requires_external = (imports or {})[path] or {},
        })
      elseif evidence.wants(path) then
        unread[#unread + 1] = path
      end
    end
    ir.route_evidence = evidence.gather(unread, ir.nodes, function(dir)
      return vim.tbl_map(function(name)
        return { name = name }
      end, (on_disk or {})[dir] or {})
    end)
    ---@diagnostic disable-next-line: return-type-mismatch
    return ir
  end

  ---The routes of a tree as lines, one per segment: indentation, segment, kind, URL, roles.
  local function lines(routes)
    if not routes then
      return "none"
    end
    local out = {}
    local function show(n, depth)
      local roles = {}
      for role in pairs(n.files) do
        roles[#roles + 1] = role
      end
      table.sort(roles)
      out[#out + 1] = ("%s%s %s %s%s {%s}"):format(
        ("  "):rep(depth),
        n.segment,
        n.kind,
        n.url or "-",
        n.handler and " handler" or "",
        table.concat(roles, ",")
      )
      for _, child in ipairs(n.children) do
        show(child, depth + 1)
      end
    end
    for _, root in ipairs(routes.roots) do
      out[#out + 1] = ("== %s %s %s %d"):format(
        root.dir,
        root.router,
        root.framework or "-",
        root.routes
      )
      show(root, 0)
    end
    return table.concat(out, "\n")
  end

  ---The segment of a directory.
  local function at(routes, dir)
    local found
    local function walk(n)
      if n.dir == dir then
        found = n
      end
      for _, child in ipairs(n.children) do
        walk(child)
      end
    end
    for _, root in ipairs(routes.roots) do
      walk(root)
    end
    return assert(found, "no segment " .. dir)
  end

  ---@param name string A directory of TESTS/fixtures.
  ---@param config table
  local function scan(name, config)
    local docmap = require("docmap")
    local opts = require("docmap.config").build(cwd .. "/TESTS/fixtures/" .. name, config)
    local ir, findings = docmap.scan_full(opts)
    return ir, docmap.render.html(ir, findings, opts), docmap.to_json(ir)
  end

  -- ── SvelteKit ────────────────────────────────────────────────────────────
  do
    local r = "web/src/routes/"
    local routes = endpoints.file_routes(tree({
      r .. "+layout.svelte",
      r .. "+layout.server.ts",
      r .. "+page.svelte",
      r .. "+error.svelte",
      r .. "(app)/+layout.svelte",
      r .. "(app)/item/+layout@.svelte",
      r .. "(app)/item/[id]/+page@(app).svelte",
      r .. "blog/+page.svelte",
      r .. "blog/+page.ts",
      r .. "blog/Card.svelte",
      r .. "blog/pages/_app.tsx",
      r .. "blog/app/page.tsx",
      r .. "blog/[slug]/+page.svelte",
      r .. "blog/[slug]/+page.server.js",
      r .. "blog/[slug]/+page.test.ts",
      r .. "fruit/[name=fruit]/+page.svelte",
      r .. "files/[...rest]/+page.svelte",
      r .. "[[lang]]/about/+page.svelte",
      r .. "v-[major].[minor]/+page.svelte",
      r .. "[x+2e]well-known/keys/+server.js",
      r .. "feed/+page.svelte",
      r .. "feed/+server.ts",
      r .. "form/+page.server.ts",
      r .. "only-layout/+layout.svelte",
      r .. "typo/page.svelte",
      r .. "typo/+Page.svelte",
      "web/src/lib/util.ts",
    }))
    eq(
      lines(routes),
      table.concat({
        "== web/src/routes sveltekit sveltekit 11",
        "web/src/routes root / {error,layout,layout server,page}",
        "  (app) group - {layout}",
        "    item static - {layout}",
        "      [id] dynamic /item/[id] {page}",
        "  [x+2e]well-known static - {}",
        "    keys static /.well-known/keys handler {route}",
        "  blog static /blog {page,page load}",
        "    [slug] dynamic /blog/[slug] {page,page server}",
        "  feed static /feed {page,route}",
        "  files static - {}",
        "    [...rest] catchall /files/[...rest] {page}",
        "  form static /form {page server}",
        "  fruit static - {}",
        "    [name=fruit] dynamic /fruit/[name=fruit] {page}",
        "  only-layout static - {layout}",
        "  v-[major].[minor] dynamic /v-[major].[minor] {page}",
        "  [[lang]] option - {}",
        "    about static /[[lang]]/about {page}",
      }, "\n"),
      "sveltekit: a `+page` or a `+server` makes a route, a group is not in the URL, an escape is the character it "
        .. "stands for; a file without `+`, a test beside a page and a folder called `app` or `pages` below are no routes"
    )
    eq(
      at(routes, r .. "(app)/item").resets,
      { layout = "" },
      "sveltekit: +layout@ resets to the root layout"
    )
    eq(
      at(routes, r .. "(app)/item/[id]").resets,
      { page = "(app)" },
      "sveltekit: +page@(app) names the layout it goes back to"
    )
    eq(
      routes.roots[1].unread,
      { "svelte" },
      "sveltekit: the root says which files are known by name only"
    )
    eq(
      at(routes, r .. "blog").files.page,
      r .. "blog/+page.svelte",
      "sveltekit: a role names the file, node or not"
    )

    -- an escape that is no character: the name goes into the page as JSON, which holds valid UTF-8 only
    do
      local names = require("docmap.core.route_names")
      local got = {}
      for _, name in ipairs({
        "[u+D83E][u+DD2A]",
        "[u+d83e]",
        "[u+110000]",
        "[x+ffffffffffff]",
        "[u+10FFFF]",
      }) do
        got[#got + 1] = select(2, names.kit_segment(name))
      end
      eq(
        got,
        {
          vim.fn.nr2char(0x1F92A, true),
          "[u+d83e]",
          "[u+110000]",
          "[x+ffffffffffff]",
          vim.fn.nr2char(0x10FFFF, true),
        },
        "sveltekit: a surrogate pair is one character in either case, what is none stays as written"
      )
    end

    -- no false alarm: a `routes` folder is common, the `+` files are not
    eq(
      lines(endpoints.file_routes(tree({
        "src/routes/index.ts",
        "src/routes/users.ts",
        "src/routes/page.svelte",
        "src/lib/+page.svelte",
      }))),
      "none",
      "sveltekit: a routes folder without `+` files, and a `+` file outside of one, are no route tree"
    )
    eq(
      lines(endpoints.file_routes(tree({ "src/routes/+layout.svelte" }))),
      "none",
      "sveltekit: layouts alone route nothing"
    )
    eq(
      endpoints.file_routes(tree({ "packages/routes/site/src/routes/+page.svelte" })).roots[1].dir,
      "packages/routes/site/src/routes",
      "sveltekit: `src/routes` is the root before a folder above it that is called routes too"
    )
    -- a map read back from its artifact has no names of unread files: nothing is drawn rather than half a tree
    local read_back = tree({ "src/routes/+server.ts", "src/routes/+page.svelte" })
    read_back.route_evidence = nil
    eq(
      lines(endpoints.file_routes(read_back)),
      "none",
      "sveltekit: no tree without the unread names"
    )

    -- a monorepo: each framework has a tree of its own
    local mono = endpoints.file_routes(tree({
      "apps/site/src/routes/+page.svelte",
      "apps/admin/app/page.tsx",
      "apps/docs/src/routes/+page.svelte",
    }))
    eq(
      vim.tbl_map(function(root)
        return root.dir .. " " .. root.router
      end, mono.roots),
      { "apps/admin/app app", "apps/docs/src/routes sveltekit", "apps/site/src/routes sveltekit" },
      "sveltekit: beside Next.js in one repository"
    )
  end
  do
    local ir, html, artifact = scan("routes_sveltekit", { source = "src" })
    eq(
      lines(endpoints.file_routes(ir)),
      table.concat({
        "== src/routes sveltekit sveltekit 8",
        "src/routes root / {error,layout,layout server,page}",
        "  (shop) group - {layout}",
        "    cart static /cart {page}",
        "  api static - {}",
        "    health static /api/health handler {route}",
        "  blog static /blog {page}",
        "    [slug] dynamic /blog/[slug] {page,page server}",
        "  docs static - {}",
        "    [...path] catchall /docs/[...path] {page}",
        "  logout static /logout {page server}",
        "  [[lang=locale]] option - {}",
        "    about static /[[lang=locale]]/about {page}",
      }, "\n"),
      "sveltekit fixture: scanned for real, the pages in .svelte files are there"
    )
    ok(html:find('"router":"sveltekit"', 1, true), "sveltekit fixture: the page carries the tree")
    ok(
      not artifact:find("route_evidence", 1, true) and not artifact:find("+page.svelte", 1, true),
      "sveltekit fixture: module_map.json does not carry the unread names"
    )
    eq(ir.meta.counts.file, 7, "sveltekit fixture: the unread files are no nodes")
  end

  -- ── Nuxt ─────────────────────────────────────────────────────────────────
  do
    local files = {
      "web/app/pages/index.vue",
      "web/app/pages/about.vue",
      "web/app/pages/account.vue",
      "web/app/pages/account/index.vue",
      "web/app/pages/account/billing.client.vue",
      "web/app/pages/account@side.vue",
      "web/app/pages/parent.vue",
      "web/app/pages/parent/child.vue",
      "web/app/pages/(marketing)/pricing.vue",
      "web/app/pages/users-[group]/[id].vue",
      "web/app/pages/[[lang]]/help.vue",
      "web/app/pages/docs/[...slug].vue",
      "web/app/pages/tags/[tag]+.vue",
      "web/app/pages/feed.tsx",
      "web/app/pages/-draft.vue",
      "web/app/pages/feed.test.ts",
      "web/app/pages/feed.spec.tsx",
      "web/app/components/page.tsx",
      "web/app/middleware/route.ts",
      "web/server/api/users/index.get.ts",
      "web/server/api/users/index.post.ts",
      "web/server/api/users/[id].delete.ts",
      "web/server/api/hello.ts",
      "web/server/api/debug.get.dev.ts",
      "web/server/api/data.json.ts",
      "web/server/api/[...].ts",
      "web/server/api/hello.test.ts",
      "web/server/api/types.d.ts",
      "web/server/routes/(seo)/sitemap.xml.mjs",
      "web/server/middleware/log.ts",
      "web/server/utils/db.ts",
    }
    local routes = endpoints.file_routes(tree(files, nil, { web = { "nuxt.config.ts" } }))
    eq(
      lines(routes),
      table.concat({
        "== web/app/pages nuxt nuxt 12",
        "web/app/pages root / {page}",
        "  (marketing) group - {}",
        "    pricing static /pricing {page}",
        "  about static /about {page}",
        "  account static /account {layout,page,view side}",
        "    billing static /account/billing {page}",
        "  docs static - {}",
        "    [...slug] catchall /docs/[...slug] {page}",
        "  feed static /feed {page}",
        "  parent static /parent {page}",
        "    child static /parent/child {page}",
        "  tags static - {}",
        "    [tag]+ catchall /tags/[tag]+ {page}",
        "  users-[group] dynamic - {}",
        "    [id] dynamic /users-[group]/[id] {page}",
        "  [[lang]] option - {}",
        "    help static /[[lang]]/help {page}",
        "== web/server/api nitro nuxt 6",
        "web/server/api root - {}",
        "  data.json static /api/data.json handler {route}",
        "  debug static /api/debug handler {get dev}",
        "  hello static /api/hello handler {route}",
        "  users static /api/users handler {get,post}",
        "    [id] dynamic /api/users/[id] handler {delete}",
        "  [...] catchall /api/[...] handler {route}",
        "== web/server/routes nitro nuxt 1",
        "web/server/routes root - {}",
        "  (seo) group - {}",
        "    sitemap.xml static /sitemap.xml handler {route}",
      }, "\n"),
      "nuxt: pages and handlers are trees of their own; tests, declarations, `-` files, middleware and components are none"
    )
    eq(
      at(routes, "web/app/pages/account").files.layout,
      "web/app/pages/account.vue",
      "nuxt: beside an index the file of the same name is the layout"
    )

    -- no false alarm: `pages` and `server` folders are common, the config is Nuxt's
    eq(
      lines(endpoints.file_routes(tree(files))),
      lines(endpoints.file_routes(tree({
        "web/app/components/page.tsx",
        "web/app/middleware/route.ts",
      }))),
      "nuxt: without its config no Nuxt tree, and no .vue file gets into another one"
    )
    eq(
      lines(
        endpoints.file_routes(
          tree(
            { "src/pages/Home.vue", "server/api/users.ts" },
            nil,
            { [""] = { "vite.config.ts", "nuxt.config.md" } }
          )
        )
      ),
      "none",
      "nuxt: a Vite project with a pages folder is none"
    )
    eq(
      lines(
        endpoints.file_routes(
          tree(
            { "pages/_app.tsx", "pages/index.tsx", "pages/Widget.vue" },
            { ["pages/index.tsx"] = { "next/link" } }
          )
        )
      ),
      "== pages pages next 1\npages root / {app,page}",
      "nuxt: a .vue file in a Next.js pages directory is no page of it"
    )
    for _, dir in ipairs({ "pages", "src/pages" }) do
      eq(
        lines(
          endpoints.file_routes(tree({ dir .. "/a.vue" }, nil, { [""] = { "nuxt.config.js" } }))
        ),
        ("== %s nuxt nuxt 1\n%s root - {}\n  a static /a {page}"):format(dir, dir),
        "nuxt: " .. dir .. " of a project at the repository root"
      )
    end

    -- a monorepo
    local mono = endpoints.file_routes(tree({
      "apps/shop/pages/index.vue",
      "apps/admin/pages/index.vue",
      "apps/admin/pages/_app.tsx",
      "apps/web/app/page.tsx",
      "apps/kit/src/routes/+page.svelte",
      "packages/ui/pages/Demo.vue",
    }, nil, { ["apps/shop"] = { "nuxt.config.ts" } }))
    eq(
      vim.tbl_map(function(root)
        return root.dir .. " " .. root.router .. " " .. root.routes
      end, mono.roots),
      {
        "apps/admin/pages pages 0",
        "apps/kit/src/routes sveltekit 1",
        "apps/shop/pages nuxt 1",
        "apps/web/app app 1",
      },
      "nuxt: beside the others in one repository"
    )
  end
  do
    local ir, html, artifact = scan("routes_nuxt", { source = { "app", "server" } })
    eq(
      lines(endpoints.file_routes(ir)),
      table.concat({
        "== app/pages nuxt nuxt 4",
        "app/pages root / {page}",
        "  (legal) group - {}",
        "    imprint static /imprint {page}",
        "  blog static - {}",
        "    [slug] dynamic /blog/[slug] {page}",
        "  [...missing] catchall /[...missing] {page}",
        "== server/api nitro nuxt 2",
        "server/api root - {}",
        "  posts static /api/posts handler {get,post}",
        "    [id] dynamic /api/posts/[id] handler {get}",
        "== server/routes nitro nuxt 1",
        "server/routes root - {}",
        "  robots.txt static /robots.txt handler {route}",
      }, "\n"),
      "nuxt fixture: scanned for real, the config is found outside of what is scanned"
    )
    ok(html:find('"router":"nitro"', 1, true), "nuxt fixture: the page carries the trees")
    ok(
      not artifact:find(".vue", 1, true),
      "nuxt fixture: module_map.json does not carry the unread names"
    )
  end

  -- ── Remix and React Router ───────────────────────────────────────────────
  do
    local r = "app/routes/"
    local remix = { ["app/root.tsx"] = { "@remix-run/react" } }
    local routes = endpoints.file_routes(tree({
      "app/root.tsx",
      r .. "_index.tsx",
      r .. "reports.$id[.pdf].ts",
      r .. "[$]price.tsx",
      r .. "[[so-weird]].tsx",
      r .. "weird-url.[_index].tsx",
      r .. "[__]secret.tsx",
      r .. "tail[_].tsx",
      r .. "blog_.$slug_.edit.tsx",
      r .. "(en).about.tsx",
      r .. "_auth._index.tsx",
      r .. "notes.mdx",
      r .. ".hidden.tsx",
      r .. "styles.css",
      r .. "both/index.tsx",
      r .. "both/route.tsx",
      r .. "deep/er/route.tsx",
      "app/components/pages/index.tsx",
    }, remix))
    eq(
      lines(routes),
      table.concat({
        "== app/routes remix remix 12",
        "app/routes root / {page}",
        "  _auth group / {page}",
        "  [$]price static /$price {page}",
        "  [[so-weird]] static /[so-weird] {page}",
        "  [__]secret static /__secret {page}",
        "  blog_ static - {}",
        "    $slug_ dynamic - {}",
        "      edit static /blog/$slug/edit {page}",
        "  both static /both {page}",
        "  notes static /notes {page}",
        "  reports static - {}",
        "    $id[.pdf] dynamic /reports/$id.pdf {page}",
        "  tail[_] static /tail_ {page}",
        "  weird-url static - {}",
        "    [_index] static /weird-url/_index {page}",
        "  (en) option - {}",
        "    about static /(en)/about {page}",
      }, "\n"),
      "remix: brackets take their content literally, a parameter with an escape in it stays one, a hidden file and a "
        .. "folder in a folder are no routes"
    )
    eq(at(routes, r .. "both").files.page, r .. "both/route.tsx", "remix: `route` before `index`")
    eq(routes.roots[1].config, nil, "remix: no config, no word of one")

    -- React Router: app/routes.ts decides, and only its imports are known
    local files = { "app/root.tsx", "app/routes.ts", r .. "home.tsx", r .. "users.$id.tsx" }
    local function rr(imports, extra)
      return endpoints.file_routes(
        tree(files, vim.tbl_extend("force", { ["app/routes.ts"] = imports }, extra or {}))
      )
    end
    local flat = rr({ "@react-router/dev/routes", "@react-router/fs-routes" })
    eq(
      lines(flat),
      table.concat({
        "== app/routes react-router react-router 2",
        "app/routes root - {}",
        "  home static /home {page}",
        "  users static - {}",
        "    $id dynamic /users/$id {page}",
      }, "\n"),
      "react router: with the file convention in app/routes.ts"
    )
    eq(flat.roots[1].config, "app/routes.ts", "react router: the root names the config")
    local own = rr({ "@react-router/dev/routes" })
    eq(
      lines(own),
      "== app react-router react-router 0\napp root - {}",
      "react router: routes written out in app/routes.ts are not guessed from the files"
    )
    eq(
      own.roots[1].config,
      "app/routes.ts",
      "react router: the root names the config it did not read"
    )
    eq(
      lines(rr({ "@remix-run/route-config" }, remix)),
      "== app remix remix 0\napp root - {}",
      "remix: with a config of its own"
    )
    eq(
      lines(rr({ "@remix-run/route-config", "@remix-run/fs-routes" }, remix)):match("[^\n]+"),
      "== app/routes remix remix 2",
      "remix: with fs-routes in the config"
    )
    -- no false alarm
    eq(
      lines(rr({ "react-router" })),
      "none",
      "react router: as a library it routes nothing by file"
    )
    eq(
      lines(rr({}, { ["app/root.tsx"] = { "@react-router/node" } })),
      "none",
      "react router: no app/routes.ts that says so, no routes"
    )
    eq(
      vim.tbl_map(
        function(root)
          return root.dir .. " " .. root.router
        end,
        endpoints.file_routes(tree({
          "apps/one/app/root.tsx",
          "apps/one/app/routes/a.tsx",
          "apps/two/app/routes/page.tsx",
        }, { ["apps/one/app/root.tsx"] = { "@remix-run/react" } })).roots
      ),
      { "apps/one/app/routes remix", "apps/two/app app" },
      "remix: beside a Next.js app that has a folder called routes"
    )
  end

  -- What app/routes.ts imports is read by the typescript parser, unlike the names.
  if
    pcall(vim.treesitter.language.add, "typescript") and vim.treesitter.language.add("typescript")
  then
    local ir = scan("routes_react_router", { source = "app" })
    eq(
      lines(endpoints.file_routes(ir)),
      table.concat({
        "== app/routes react-router react-router 5",
        "app/routes root / {page}",
        "  _auth group - {}",
        "    login static /login {page}",
        "  concerts static /concerts {layout,page}",
        "    $city dynamic /concerts/$city {page}",
        "  reports static - {}",
        "    $id[.pdf] dynamic /reports/$id.pdf {page}",
      }, "\n"),
      "react router fixture: scanned for real"
    )
  else
    H.no_parser("typescript", "react router fixture")
  end

  -- ── The boxes, in node ───────────────────────────────────────────────────
  if vim.fn.executable("node") == 0 then
    return
  end
  ---Every box of a map's route trees as the page's own code says it: dir to { class, first line, second line, tooltip }.
  ---@param routes Docmap.Routes
  local function boxes(routes)
    local program = table.concat({
      "var PAD = 20, BOX_W = 168, BOX_H = 52, GAP_X = 16, MAX_HNODES = 90;",
      "var IR = { nodes: [], edges: [], root: 'src', routes: "
        .. require("docmap.core.json").encode(routes)
        .. " }, byId = {}, depOut = {}, depIn = {}, findByNode = {};",
      'var state = { tab: "hierarchy", view: "routes", hidden: [] };',
      "var hstage = { classList: { toggle: function(){} } }, hboxes = {};",
      "var haltBody = { addEventListener: function(){} }, haltBar = {};",
      "var document = { getElementById: function(){ return { addEventListener: function(){} }; } };",
      "function esc(s){ return String(s); } function navigate(){} function isHidden(){ return false; }",
      H.page_i18n_js(),
      require("docmap.core.render.html.js.10b_maps"),
      "var out = { layers: layoutRoutes('nowhere').layers, boxes: {} };",
      "Object.keys(routeNodes().byKey).forEach(function(key){ var s = routeBoxSpec(key);",
      '  out.boxes[key.slice(6)] = [s.cls].concat(/hnm">(.*?)<.*hline">(.*?)</.exec(s.html).slice(1), s.title); });',
      "console.log(JSON.stringify(out));",
    }, "\n")
    local tmp = vim.fn.tempname() .. ".js"
    H.write(tmp, vim.split(program, "\n", { plain = true }))
    local result = vim.system({ "node", tmp }, { text = true }):wait()
    pcall(os.remove, tmp)
    eq(result.code, 0, "boxes: the slice runs on its own — " .. vim.trim(result.stderr or ""))
    return vim.json.decode(result.stdout)
  end

  do
    local r = "src/routes"
    local got = boxes(endpoints.file_routes(tree({
      r .. "/+page.svelte",
      r .. "/(app)/item/+page@(app).svelte",
      r .. "/feed/+page.svelte",
      r .. "/feed/+server.ts",
      r .. "/[[lang]]/+layout@.svelte",
      r .. "/[[lang]]/about/+page.svelte",
    })))
    eq(#got.layers, 3, "sveltekit boxes: a layer per depth")
    eq(got.boxes[r], {
      "hnode rt-root rt-route",
      r,
      "SvelteKit · 4 routes",
      r
        .. "\npage at /\nSvelteKit\nknown by name only, docmap does not read these files: .svelte\npage: "
        .. r
        .. "/+page.svelte",
    }, "sveltekit boxes: the root names the framework, counts, and says what it knows by name only")
    eq(got.boxes[r .. "/feed"][3], "/feed · page and handler", "sveltekit boxes: both at one URL")
    ok(
      got.boxes[r .. "/(app)/item"][4]:find(
        "its page leaves the layouts in between; the next one around it: (app)",
        1,
        true
      ),
      "sveltekit boxes: a page that leaves its layouts says so"
    )
    local lang = got.boxes[r .. "/[[lang]]"]
    eq(
      { lang[1], lang[3] },
      { "hnode rt-option", "optional segment" },
      "sveltekit boxes: an optional segment"
    )
    ok(
      lang[4]:find("the next one around it: the root layout", 1, true),
      "sveltekit boxes: +layout@"
    )
  end

  do
    local got = boxes(endpoints.file_routes(tree({
      "pages/index.vue",
      "server/api/users.get.ts",
      "server/api/users.post.ts",
    }, nil, { [""] = { "nuxt.config.ts" } })))
    eq(got.boxes["pages"][3], "Nuxt · 1 route", "nuxt boxes: the pages")
    eq(got.boxes["server/api"][3], "Nuxt (Nitro) · 1 route", "nuxt boxes: the handlers")
    eq(got.boxes["server/api/users"], {
      "hnode rt-static rt-route rt-handler",
      "users",
      "/api/users · handler",
      "server/api/users\nrequest handler at /api/users\nget: server/api/users.get.ts\npost: server/api/users.post.ts",
    }, "nuxt boxes: one URL, a file per method")
  end
  do
    local function rr(imports)
      return boxes(endpoints.file_routes(tree({ "app/routes.ts", "app/routes/a.tsx" }, {
        ["app/routes.ts"] = imports,
      })))
    end
    local own = rr({ "@react-router/dev/routes" }).boxes.app
    eq(
      own[3],
      "React Router · routes written in a config",
      "react router boxes: no number where none is known"
    )
    ok(
      own[4]:find("the routes are written in app/routes.ts, which docmap does not read", 1, true),
      own[4]
    )
    local flat = rr({ "@react-router/fs-routes" }).boxes
    eq(flat["app/routes"][3], "React Router · 1 route", "react router boxes: the files are drawn")
    ok(
      flat["app/routes"][4]:find("app/routes.ts may add, rename or leave out routes", 1, true),
      flat["app/routes"][4]
    )
    ok(
      flat["app/routes/a"][4]:find("route module at /a (a page", 1, true),
      "react router boxes: a route module is not called a page"
    )
  end
end
