---@module 'docmap.testing.checkouts'
--- The folders of a directory of sibling checkouts, as every question about "the other repositories" sees them.
---
--- Hidden folders are no checkouts and do not count towards the limit: a directory where tools leave many of them
--- used to reach it before the first checkout, and the answer then looked like "nobody is affected". What the limit
--- leaves out is said, never dropped.

local M = {}

---How many folders are looked at, so that a directory that is no list of checkouts ends.
M.MAX_FOLDERS = 500

---@param dir string Existing directory, forward slashes, no trailing slash.
---@param limit? integer Defaults to `MAX_FOLDERS`.
---@return { name: string, root: string }[] folders Sorted by name.
---@return string|nil note Set when folders were left out.
function M.list(dir, limit)
  limit = limit or M.MAX_FOLDERS
  local uv = vim.uv or vim.loop
  local names = {}
  for name, kind in vim.fs.dir(dir) do
    if name:sub(1, 1) ~= "." and (kind == "directory" or kind == "link") then
      local st = uv.fs_stat(dir .. "/" .. name)
      if st and st.type == "directory" then
        names[#names + 1] = name
      end
    end
  end
  table.sort(names)
  local out = {}
  for i = 1, math.min(#names, limit) do
    out[i] = { name = names[i], root = dir .. "/" .. names[i] }
  end
  if #names > limit then
    return out,
      ("the consumers directory has %d folders and only the first %d by name were looked at: the others are not measured"):format(
        #names,
        limit
      )
  end
  return out, nil
end

return M
