-- TESTS/routes_output_dirs_spec.lua — route segments called like build output.
--
-- The scan leaves directories called `build`, `dist`, `out`, `target` and `vendor` out. Below the route directory of a
-- file-based router they are segments of a URL (`app/build/page.tsx` is `/build`) and are read; everywhere else, and
-- in a project without such a router, nothing changes. Trees on disk, because this is about the walk; the names of the
-- files are enough for the routers, so no parser is needed.

return function(H)
  local ok = H.ok
  ---Equal in value, tables included.
  local function eq(actual, expected, msg)
    ok(
      vim.deep_equal(actual, expected),
      ("%s: got %s, expected %s"):format(msg, vim.inspect(actual), vim.inspect(expected))
    )
  end
  local scan = require("docmap.core.scan")
  local endpoints = require("docmap.core.endpoints")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  local n = 0

  ---@param files string[]
  ---@param overrides table?
  ---@return Docmap.IR
  local function scanned(files, overrides)
    n = n + 1
    local abs = ("%s/case%d"):format(root, n)
    for _, rel in ipairs(files) do
      local path = abs .. "/" .. rel
      vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
      local fd = assert(io.open(path, "w"))
      fd:write("export default 1;\n")
      fd:close()
    end
    return scan.scan(
      require("docmap.config").build(
        abs,
        vim.tbl_extend("force", { source = "." }, overrides or {})
      )
    )
  end

  ---@param ir Docmap.IR
  ---@return string[]
  local function urls(ir)
    local out = {}
    local function add(node)
      if node.url then
        out[#out + 1] = node.url
      end
      for _, child in ipairs(node.children) do
        add(child)
      end
    end
    local found = endpoints.file_routes(ir)
    for _, tree in ipairs(found and found.roots or {}) do
      add(tree)
    end
    table.sort(out)
    return out
  end

  ---The files of the map, in its order.
  ---@param ir Docmap.IR
  ---@return string[]
  local function files_of(ir)
    local out = {}
    for _, id in ipairs(ir.order) do
      local source = ir.nodes[id].source
      if source then
        out[#out + 1] = (source:gsub("^%./", ""))
      end
    end
    return out
  end

  ---`order` is the tree from the top, every node once: the tallies of the directories rest on it.
  ---@param ir Docmap.IR
  ---@param msg string
  local function well_formed(ir, msg)
    local walked = {}
    local function put(id, parent, depth)
      walked[#walked + 1] = id
      eq({ ir.nodes[id].parent, ir.nodes[id].depth }, { parent, depth }, msg .. ": " .. id)
      for _, child in ipairs(ir.nodes[id].children) do
        put(child, id, depth + 1)
      end
    end
    put(ir.root, nil, 0)
    eq(ir.order, walked, msg .. ": the order")
    eq(#vim.tbl_keys(ir.nodes), #walked, msg .. ": every node is in the tree")
  end

  -- Next.js, both routers
  do
    local ir = scanned({
      "app/page.tsx",
      "app/about/page.tsx",
      "app/build/page.tsx",
      "app/build/target/[id]/page.tsx",
      "app/build/node_modules/x/page.tsx",
      "app/zoo/page.tsx",
      "app/zoo/dist/out/page.tsx",
      "app/zoo/vendor/route.ts",
      "app/zoo/venv/page.tsx",
      "app/zoo/.next/page.tsx",
    })
    eq(
      urls(ir),
      {
        "/",
        "/about",
        "/build",
        "/build/target/[id]",
        "/zoo",
        "/zoo/dist/out",
        "/zoo/vendor",
      },
      "next app: the segments called like output are routes, node_modules, venv and .next are none"
    )
    eq(files_of(ir), {
      "app/about/page.tsx",
      "app/build/target/[id]/page.tsx",
      "app/build/page.tsx",
      "app/zoo/dist/out/page.tsx",
      "app/zoo/vendor/route.ts",
      "app/zoo/page.tsx",
      "app/page.tsx",
    }, "next app: they stand where their name sorts them")
    well_formed(ir, "next app")
    eq(ir.meta.counts.file, 7, "next app: the files are counted")
    eq(ir.nodes[ir.root].stats.files_lua, 7, "next app: and rolled up to the root")
  end
  eq(
    urls(scanned({ "src/pages/_app.tsx", "src/pages/index.tsx", "src/pages/target/vendor.tsx" })),
    { "/", "/target/vendor" },
    "next pages"
  )

  -- SvelteKit and Nuxt: pages no backend reads, known by name
  eq(
    urls(scanned({
      "src/routes/+page.svelte",
      "src/routes/out/+page.svelte",
      "src/routes/build/+server.ts",
      "src/lib/build/+page.svelte",
    })),
    { "/", "/build", "/out" },
    "sveltekit"
  )
  eq(
    urls(scanned({
      "nuxt.config.ts",
      "pages/index.vue",
      "pages/dist/index.vue",
      "server/api/users.get.ts",
      "server/api/build/status.get.ts",
      "server/build/tool.ts",
    })),
    { "/", "/api/build/status", "/api/users", "/dist" },
    "nuxt"
  )

  -- Remix and React Router are told by what a file imports, which takes a parser: the rule itself.
  do
    local function below(imports)
      local nodes, order = {}, {}
      for path, modules in pairs(imports) do
        nodes[path] = { kind = "file", path = path, source = path, requires_raw = {} }
        for _, module in ipairs(modules) do
          table.insert(nodes[path].requires_raw, { module = module })
        end
        order[#order + 1] = path
      end
      table.sort(order)
      return endpoints.below_routes(nodes, order, { unread = {}, nuxt = {} })
    end
    local remix =
      below({ ["./app/root.tsx"] = { "@remix-run/react" }, ["./app/routes/a.tsx"] = {} })
    eq(remix("./app/routes/build"), true, "remix: below app/routes")
    eq(remix("./app/build"), false, "remix: not elsewhere in app")
    eq(remix("./app/routes-old/build"), false, "remix: nor beside it")
    local config = below({ ["app/routes.ts"] = { "@react-router/dev/routes" } })
    eq(config("app/routes/build"), true, "react router: also where a config names the routes")
    eq(config("app/build"), false, "react router: not in the whole app")
    eq(below({ ["app/x.tsx"] = {} })("app/routes/build"), false, "no router: nothing")
  end

  -- What stays out
  do
    local ir = scanned({
      "app/page.tsx",
      "app/build/page.tsx",
      "app/dist/page.tsx",
      "app/dist/deep/page.tsx",
    }, { exclude = { "app/dist" } })
    eq(urls(ir), { "/", "/build" }, "exclude: what the reader excluded stays out")
    ir = scanned({ "app/page.tsx", "app/build/page.tsx", "app/build/x/page.tsx" }, {
      exclude = { "app/build/x" },
    })
    eq(urls(ir), { "/", "/build" }, "exclude: also below such a segment")
  end
  for what, files in pairs({
    ["the built copy of a project"] = {
      "app/page.tsx",
      "dist/app/page.tsx",
      "dist/app/x/page.tsx",
      "packages/build/app/page.tsx",
      "build/server/pages/_app.js",
    },
    ["output beside the routes"] = {
      "app/page.tsx",
      "src/build/x.ts",
      "server/dist/y.ts",
      "lib/app/build/z.ts",
    },
  }) do
    local ir = scanned(files)
    eq(files_of(ir), { "app/page.tsx" }, what .. " stays out")
    eq(urls(ir), { "/" }, what .. ": no routes")
  end
  do
    -- `app`, `pages`, `routes` and `server` without a router: the map of before
    local source = { "app/main.ts", "pages/home.ts", "server/routes/a.ts" }
    local output = { "app/build/a.ts", "pages/dist/page.ts", "server/routes/out/b.ts" }
    local plain = scanned(source)
    local both = scanned(vim.list_extend(vim.deepcopy(source), output))
    eq(files_of(both), files_of(plain), "no router: no file more")
    eq(both.order, plain.order, "no router: no node more")
    eq(both.meta.counts, plain.meta.counts, "no router: the same counts")
  end

  -- A route directory is not made by what is only in such a folder.
  eq(files_of(scanned({ "app/dist/page.tsx", "x.ts" })), { "x.ts" }, "only output: nothing is read")

  -- A link back up the tree ends there too.
  do
    n = n + 1
    local abs = ("%s/case%d"):format(root, n)
    vim.fn.mkdir(abs .. "/app/build", "p")
    for _, file in ipairs({ "/app/page.tsx", "/app/build/page.tsx" }) do
      assert(io.open(abs .. file, "w")):close()
    end
    if vim.uv.fs_symlink(abs .. "/app", abs .. "/app/build/up", { dir = true }) then
      local ir = scan.scan(require("docmap.config").build(abs, { source = "." }))
      eq(urls(ir), { "/", "/build" }, "a link up: read once")
      well_formed(ir, "a link up")
    end
  end

  vim.fn.delete(root, "rf")
end
