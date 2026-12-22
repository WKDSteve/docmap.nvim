# Facts

## Loading

- [x] `M.load` never requires a module
      <!-- @ref lua/a.lua:4 -->
      <!-- @verified 2026-01-10 -->
- [x] The module table is returned as it is
      <!-- @ref lua/b.lua -->
      <!-- @verified 2026-01-10 -->
- [ ] Nobody has read this one yet
      <!-- @ref lua/a.lua -->

## What must not go out

- [x] The key is only a stand-in
      <!-- @ref keys/server.pem -->
      <!-- @verified 2026-01-10 -->
- [x] Every module is small
      <!-- @ref lua/*.lua -->
      <!-- @verified 2026-01-10 -->
- [x] The file outside is somebody else's
      <!-- @ref ../agent/project/lua/a.lua -->
      <!-- @verified 2026-01-10 -->
- [x] The big file is generated
      <!-- @ref lua/big.lua -->
      <!-- @verified 2026-01-10 -->
- [x] A fact about the project, not about a file
