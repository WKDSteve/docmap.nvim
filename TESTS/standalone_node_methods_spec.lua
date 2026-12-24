-- TESTS/standalone_node_methods_spec.lua — the node methods `standalone/treesitter.lua` adds to the binding.
--
-- The binding is a rock this spec does not ask for. Its nodes are played by Neovim's own behind the methods the
-- binding has (`src/node.c` of xcb-xwii/lua-tree-sitter), and what is added on top has to answer as Neovim does.

return function(H)
  local eq, ok = H.eq, H.ok
  local shim = dofile((vim.fn.getcwd():gsub("\\", "/")) .. "/standalone/treesitter.lua")

  local function joined(...)
    return table.concat({ ... }, " ")
  end

  local index = {}
  local function wrap(node)
    return node and setmetatable({ node = node }, { __index = index })
  end
  local function point(row, column)
    return {
      row = function()
        return row
      end,
      column = function()
        return column
      end,
    }
  end
  function index:type()
    return self.node:type()
  end
  function index:is_named()
    return self.node:named()
  end
  function index:child_count()
    return self.node:child_count()
  end
  function index:child(i)
    return wrap(self.node:child(i))
  end
  function index:field_name_for_child(i)
    local at = 0
    for _, field in self.node:iter_children() do
      if at == i then
        return field
      end
      at = at + 1
    end
  end
  function index:start_byte()
    return (select(3, self.node:start()))
  end
  function index:end_byte()
    return (select(3, self.node:end_()))
  end
  function index:start_point()
    local row, column = self.node:start()
    return point(row, column)
  end
  function index:end_point()
    local row, column = self.node:end_()
    return point(row, column)
  end
  local own_child = index.child
  shim.add_node_methods(index)
  ok(index.child == own_child, "node methods: what the binding has stays")

  local source = "local function f(a, b)\n  return g(a)(b), { f = f }\nend\nf(1, 2)\n"
  local root = vim.treesitter.get_string_parser(source, "lua"):parse()[1]:root()
  local seen, nodes = {}, 0
  local function visit(real, node, path)
    nodes = nodes + 1
    eq(node:named(), real:named(), "node methods: named() at " .. path)
    eq(joined(node:range()), joined(real:range()), "node methods: range() at " .. path)
    eq(joined(node:start()), joined(real:start()), "node methods: start() at " .. path)
    eq(joined(node:end_()), joined(real:end_()), "node methods: end_() at " .. path)
    eq(node:id(), wrap(real):id(), "node methods: id() is the same for a second look at " .. path)
    ok(not seen[node:id()], "node methods: id() is another one for another node, at " .. path)
    seen[node:id()] = true
    local next_child = node:iter_children()
    local i = 0
    for child, field in real:iter_children() do
      local got, got_field = next_child()
      eq(got_field, field, "node methods: the field of child " .. i .. " of " .. path)
      visit(child, got, path .. "/" .. child:type())
      i = i + 1
    end
    eq(next_child(), nil, "node methods: no child more than there are, at " .. path)
  end
  visit(root, wrap(root), root:type())
  ok(nodes > 30, "node methods: the tree was walked, " .. nodes .. " nodes")

  local call = root:named_child(1)
  local name = call:field("name")[1]
  eq(#wrap(call):field("name"), 1, "node methods: field() finds the callee")
  eq(wrap(call):field("name")[1]:id(), wrap(name):id(), "node methods: and it is that node")
end
