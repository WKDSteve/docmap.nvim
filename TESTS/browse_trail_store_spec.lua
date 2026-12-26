-- TESTS/browse_trail_store_spec.lua — the trail file: written atomically, and merged with what another Neovim
-- instance wrote since this one read it.

return function(H)
  local eq, ok = H.eq, H.ok
  local trail = require("docmap.editor.browse.trail")
  local store = require("docmap.editor.browse.trail_store")

  local file = vim.fn.tempname() .. "/trails.json"
  local real_path = store.path
  store.path = function()
    return file
  end
  local root = "trail-store-root"
  local function pin(id)
    return { mode = "call", id = id, label = id }
  end
  local function read()
    return vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))[root]
  end
  local function ids(list)
    local out = {}
    for _, p in ipairs(list) do
      out[#out + 1] = p.id
    end
    table.sort(out)
    return table.concat(out, " ")
  end
  -- what a second instance does: change the file behind this one's back
  local function other(change)
    local all = vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
    change(all[root])
    vim.fn.writefile({ vim.json.encode(all) }, file)
  end

  local passed, err = pcall(function()
    trail.reset()
    store.reset()
    store.hydrate(root)
    trail.toggle(root, pin("a"))
    trail.toggle(root, pin("b"))
    store.schedule(root)
    ok(store.save_named(root, "mine"))

    other(function(entry)
      entry.current[#entry.current + 1] = pin("theirs")
      entry.saved.theirs = { pin("t") }
    end)
    trail.toggle(root, pin("a")) -- unpinned here
    store.schedule(root)
    ok(store.flush())
    eq(ids(read().current), "b theirs", "their pin stays, the one removed here does not come back")
    ok(read().saved.mine and read().saved.theirs, "both named trails")

    ok(store.delete_named(root, "mine"))
    eq(read().saved.mine, nil, "a trail deleted here is gone")
    ok(read().saved.theirs, "the other one stays")

    -- a write that fails half way leaves the file as it was
    local before = table.concat(vim.fn.readfile(file), "\n")
    local uv = vim.uv or vim.loop
    local rename = uv.fs_rename
    -- a full disk: any other refusal of the rename makes lib.nvim write the file in place
    local function full_disk()
      return nil, "ENOSPC: no space left on device", "ENOSPC"
    end
    uv.fs_rename = full_disk
    trail.toggle(root, pin("c"))
    store.schedule(root)
    local written = store.flush()
    uv.fs_rename = rename
    eq(written, false)
    eq(table.concat(vim.fn.readfile(file), "\n"), before)

    -- and nothing of it is lost: the next flush writes it, without a new change
    ok(store.flush())
    ok(store.save_named(root, "base"))
    uv.fs_rename = full_disk
    trail.toggle(root, pin("b")) -- unpinned while the disk refuses
    store.schedule(root)
    local saved_ok = store.save_named(root, "kept")
    uv.fs_rename = rename
    eq(saved_ok, false)
    ok(store.flush())
    ok(read().saved.kept, "the named trail is in the file")
    ok(not ids(read().current):find("b", 1, true), "the removed pin is not")

    -- a broken file is kept beside itself, and a later broken version does not take the place of the first
    local function put(path, bytes)
      local fd = assert(io.open(path, "wb"))
      fd:write(bytes)
      fd:close()
    end
    local function bytes_of(path)
      local fd = io.open(path, "rb")
      local bytes = fd and fd:read("*a")
      if fd then
        fd:close()
      end
      return bytes
    end
    local function change(id)
      trail.toggle(root, pin(id))
      store.schedule(root)
      return store.flush()
    end
    put(file, "{first")
    ok(change("after-first"))
    ok(read().current, "a fresh file replaced the first broken one")
    put(file, "{second")
    ok(change("after-second"))
    eq(bytes_of(file .. ".corrupt"), "{first", "the first broken version is kept")
    eq(bytes_of(file .. ".corrupt.2"), "{second", "and so is the second")
    put(file, "[1,2]")
    ok(change("after-list"))
    eq(bytes_of(file .. ".corrupt.3"), "[1,2]", "valid JSON that is no store is kept as well")

    -- a lib.nvim without fs.quarantine copies nothing: the broken file stays, the pin waits
    local name = "lib.nvim.fs.quarantine"
    local loaded, preload = package.loaded[name], package.preload[name]
    package.loaded[name] = nil
    package.preload[name] = function()
      error("no such module")
    end
    put(file, "{third")
    local ran, flushed, why = pcall(change, "waiting")
    package.loaded[name], package.preload[name] = loaded, preload
    ok(ran, tostring(flushed))
    eq(flushed, false, "nothing is written over a broken file without a copy")
    ok(tostring(why):find("update lib.nvim", 1, true), "the reason is given")
    eq(bytes_of(file), "{third", "the broken file is untouched")
    ok(store.flush())
    eq(bytes_of(file .. ".corrupt.4"), "{third", "kept once the copy can be made")
    ok(ids(read().current):find("waiting", 1, true), "and the pin is written")

    -- single entries of the wrong shape are dropped by the next write: the file is copied first
    local function wrong_entry(id)
      return vim.json.encode({
        [root] = { current = { pin(id), { mode = "call" } }, saved = { odd = "not a list" } },
        ["other-root"] = "not an entry",
      })
    end
    local partly = wrong_entry("partly")
    put(file, partly)
    ok(change("after-partly"))
    eq(
      bytes_of(file .. ".corrupt.5"),
      partly,
      "a store with single wrong entries is kept as it was"
    )
    ok(ids(read().current):find("partly", 1, true), "the good pins stay")
    ok(change("after-clean"))
    eq(bytes_of(file .. ".corrupt.6"), nil, "a store that loses nothing is not copied")

    -- without the function, or without a copy, such a file is not replaced
    local partly_locked = wrong_entry("partly-locked")
    put(file, partly_locked)
    local had = package.loaded[name]
    package.loaded[name] = function(path)
      return path .. ".corrupt.6", false, "write failed: ENOSPC"
    end
    local ran_partly, flushed_partly = pcall(change, "partly-full")
    package.loaded[name] = had
    ok(ran_partly, tostring(flushed_partly))
    eq(flushed_partly, false, "nothing is dropped from a file whose copy failed")
    eq(bytes_of(file), partly_locked, "the file is untouched")
    ok(store.flush())
    eq(bytes_of(file .. ".corrupt.6"), partly_locked, "kept once there is room")

    -- the copy itself fails (a full disk): the same, with the reason of the copy
    put(file, "{fourth")
    local real_quarantine = package.loaded[name]
    package.loaded[name] = function(path)
      return path .. ".corrupt.7", false, "write failed: ENOSPC"
    end
    local ran_full, flushed_full, why_full = pcall(change, "disk-full")
    package.loaded[name] = real_quarantine
    ok(ran_full, tostring(flushed_full))
    eq(flushed_full, false, "nothing is written over a broken file whose copy failed")
    ok(tostring(why_full):find("ENOSPC", 1, true), "the reason of the copy is given")
    eq(bytes_of(file), "{fourth", "the broken file is untouched")
    eq(bytes_of(file .. ".corrupt.7"), nil, "and there is no copy yet")
    ok(store.flush())
    eq(bytes_of(file .. ".corrupt.7"), "{fourth", "kept once there is room")
    ok(ids(read().current):find("disk-full", 1, true), "and the pin is written")

    -- a file that is there but cannot be read is not replaced either
    local before_locked = bytes_of(file)
    local real_read = package.loaded["lib.nvim.fs.read"]
    package.loaded["lib.nvim.fs.read"] = function()
      return nil, "open failed: EBUSY"
    end
    local ran_locked, flushed_locked = pcall(change, "locked")
    package.loaded["lib.nvim.fs.read"] = real_read
    ok(ran_locked, tostring(flushed_locked))
    eq(flushed_locked, false, "an unreadable file is not replaced")
    eq(bytes_of(file), before_locked)
    ok(store.flush())
    ok(ids(read().current):find("locked", 1, true), "the pin is written once it can be read")

    -- a refusal is said: by `delete_named` to its caller, by the writes nobody waits for in a notice, once per cause
    ok(store.save_named(root, "gone"))
    local notes, runs = {}, 0
    local real_notify, real_flush = vim.notify, store.flush
    vim.notify = function(msg)
      notes[#notes + 1] = msg
    end
    store.flush = function()
      runs = runs + 1
      return real_flush()
    end
    package.loaded["lib.nvim.fs.read"] = function()
      return nil, "open failed: EBUSY"
    end
    local told, tell_err = pcall(function()
      local deleted, delete_err = store.delete_named(root, "gone")
      eq(deleted, false, "a trail that is still in the file is not reported as deleted")
      ok(tostring(delete_err):find("EBUSY", 1, true), "with the reason")
      eq(#notes, 0, "the caller has it, no notice")

      for n = 1, 2 do
        local earlier = runs
        store.schedule(root)
        ok(
          vim.wait(5000, function()
            return runs > earlier
          end, 10),
          "the debounced write ran"
        )
        eq(#notes, 1, "debounced write " .. n .. ": one notice for one cause")
      end
      ok(notes[1]:find("EBUSY", 1, true), "naming the reason")

      store.reset()
      store.attach()
      trail.toggle(root, pin("last"))
      vim.api.nvim_exec_autocmds("VimLeavePre", { group = "docmap.trail_store" })
      eq(#notes, 2, "the write on exit says it too")
    end)
    package.loaded["lib.nvim.fs.read"] = real_read
    vim.notify, store.flush = real_notify, real_flush
    if not told then
      error(tell_err, 0)
    end
    ok(store.flush())
    ok(ids(read().current):find("last", 1, true), "the pin is written once it can be")
  end)

  store.reset()
  trail.reset()
  store.path = real_path
  if not passed then
    error(err, 0)
  end
end
