---@module 'docmap.core.checklist_agent'
--- A checklist item as a question an agent run can carry.
---
--- The run over manual rules (`core/rules_api.lua`: `rules/plan`, `rules/validate`, `rules/accept`) already decides what
--- may be sent, what a request looks like and whether an answer holds up against the tree. A checklist item needs
--- exactly that and nothing else, so it is handed to those routes as a **stand-in rule**: no check, the cited file as
--- its only scope, the item's text as what is asked. The deny list, the refusal of links, the size limit and the check of
--- every quote are therefore the ones of a rules run, not a second copy of them.
---
--- **What an answer is not.** It is a proposal, and accepted by a person it is a verdict in `.rules-verdicts.json`.
--- It is never `@verified`: that word stays with the person who read the code, and nothing here (or behind the routes)
--- writes into the checklist file.
---
--- Pure: a parsed ledger in, plain tables out. No git, no file, no `vim.api`.

local M = {}

---The family of every stand-in rule, and the prefix of its id.
M.FAMILY = "CHECKLIST"

---An item whose text is longer than this (bytes) is not asked about: it is a document, not a statement.
M.MAX_TEXT_BYTES = 4000

M.QUESTION = "Does this statement still hold in the cited file as it is now? "
  .. "Answer compliant when it does, violation (quoting the lines that contradict it) when it no longer does, "
  .. "and unclear when this file alone cannot tell."

---Whether an id names a checklist item: the family and twelve hex digits, a shape no rule of a ruleset is written in.
---@param id any
---@return boolean
function M.is_id(id)
  return type(id) == "string"
    and id:match("^" .. M.FAMILY .. "%-(%x+)$") ~= nil
    and #id == #M.FAMILY + 13
end

---@class Docmap.Checklist.Identified
---@field id string
---@field item Docmap.Checklist.Item
---@field section string The heading the item stands under, `""` without one.

---Every item of the ledger with an id that survives an edit elsewhere in the file.
---
---The id is a hash of the checklist file, the cited path and the text, not of the line: adding an item above must not
---turn an accepted answer into the answer to another question. A changed text or citation is another question, and
---gets another id. The same statement twice is told apart by its order.
---@param ledger Docmap.Checklist.Result
---@return Docmap.Checklist.Identified[] In the order of the files.
function M.items(ledger)
  local out, seen = {}, {}
  for _, file in ipairs(ledger.files or {}) do
    for _, section in ipairs(file.sections or {}) do
      for _, item in ipairs(section.items or {}) do
        local key = table.concat({ item.file, item.ref or "", item.text }, "\n")
        local n = (seen[key] or 0) + 1
        seen[key] = n
        if n > 1 then
          key = key .. "\n" .. n
        end
        out[#out + 1] = {
          id = M.FAMILY .. "-" .. vim.fn.sha256(key):sub(1, 12),
          item = item,
          section = section.name or "",
        }
      end
    end
  end
  return out
end

---The stand-in rule of one item, or why there is none.
---
---`one_path` is the planner side's reading of a path (`core/rules_api.lua`): relative, inside the project, one file. It
---matters here because a scope is a glob: a citation with a `*` would send every file it matches.
---@param entry Docmap.Checklist.Identified
---@param one_path fun(path: string|nil): string|nil, string|nil
---@return table|nil rule
---@return string|nil reason
function M.rule(entry, one_path)
  local item = entry.item
  if not item.ref or item.ref == "" then
    return nil, "the item cites no file (@ref)"
  end
  local path, why = one_path(item.ref)
  if not path then
    return nil, "the cited path cannot be used: " .. tostring(why)
  end
  if item.text == "" then
    return nil, "the item has no text"
  end
  if #item.text > M.MAX_TEXT_BYTES then
    return nil, ("the item's text is too long (more than %d bytes)"):format(M.MAX_TEXT_BYTES)
  end
  local where = item.ref_line and ("%s, line %d"):format(path, item.ref_line) or path
  return {
    id = entry.id,
    severity = "info",
    title = item.text,
    text = table.concat({
      "This is an item of a checklist of facts, not a rule. Cited: " .. where .. ".",
      item.verified and ("A person last verified it on " .. item.verified .. ".")
        or "No person has verified it yet.",
    }, "\n"),
    source_file = item.file,
    source_line = item.line,
    agent = { question = M.QUESTION, include = { path } },
  },
    nil
end

return M
