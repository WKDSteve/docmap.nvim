---@module 'docmap.core.patterns'
--- The design patterns `lib.nvim.patterns.detect` finds, handed on to the IR node of the file they sit in.
---
--- **Passing on, not detecting.** The detection lives once in lib.nvim; this module runs its `scan` one time over the
--- repository and copies each finding to the node whose source file it names: pattern, confidence, `uses_lib`, and the
--- line. Confidence is the detector's own, never re-weighed here, and nothing is dropped for being low (a finding below
--- 0.6 is still a finding; whoever shows it marks it).
---
--- Opt-in (`opts.patterns`): one scan costs about 1 to 4 s over a large tree, which is fine for generating the map and
--- wrong for the editor's live rescans, so `editor/registry.lua` keeps it off. Without lib.nvim's detector on the
--- runtimepath the field is left off every node, which a consumer reads as "not scanned", never as "no patterns".

local M = {}

---@class Docmap.PatternFinding
---@field pattern string One of `lib.nvim.patterns.detect`'s names (`registry`, `debounce`, ...).
---@field confidence number 0..1, as the detector reported it.
---@field uses_lib boolean `true`: the file requires the lib.nvim module of the pattern; `false`: built by hand.
---@field line integer 1-based line in the node's source file.

---Hand the findings of `findings` to the nodes of `ir`. Pure: `findings` is the detector's list.
---@param ir Docmap.IR
---@param findings table[]
function M.attach(ir, findings)
  local by_path = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    node.patterns = {}
    local file = node.source or node.path
    if file and node.kind ~= "namespace" then
      by_path[file] = node
    end
  end
  for _, f in ipairs(findings) do
    local node = by_path[f.path]
    if node then
      node.patterns[#node.patterns + 1] = {
        pattern = f.pattern,
        confidence = f.confidence,
        uses_lib = f.uses_lib == true,
        line = f.line,
      }
    end
  end
  for _, node in pairs(ir.nodes) do
    table.sort(node.patterns, function(a, b)
      if a.line ~= b.line then
        return a.line < b.line
      end
      return a.pattern < b.pattern
    end)
    -- A mark on the class whose declaration or function holds the finding; it decides nothing about the kind.
    for _, class in ipairs(node.classes or {}) do
      local found = {}
      for _, f in ipairs(node.patterns) do
        local inside = f.line >= class.line and f.line <= class.line_end
        if class.kind == "class" then
          inside = f.line == class.line
          for _, m in ipairs(class.methods) do
            inside = inside or (f.line >= m.line and f.line <= m.line_end)
          end
        end
        if inside then
          found[#found + 1] = f
        end
      end
      class.patterns = #found > 0 and found or nil
    end
  end
end

---Scan the repository once and attach the findings (see `attach`). Does nothing when `lib.nvim.patterns.detect` is
---missing or cannot scan, so the field stays absent on every node.
---@param ir Docmap.IR
---@param opts Docmap.Opts
function M.resolve(ir, opts)
  local ok, detect = pcall(require, "lib.nvim.patterns.detect")
  if not ok or type(detect) ~= "table" or type(detect.scan) ~= "function" then
    return
  end
  local findings = detect.scan(opts.root)
  if type(findings) ~= "table" then
    return
  end
  M.attach(ir, findings)
end

return M
