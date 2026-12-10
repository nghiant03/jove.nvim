# Working on jove.nvim

See the [architecture](ARCHITECTURE.md) for module ownership and the
[contributor guide](CONTRIBUTING.md) for setup, tests, lint, and pull requests.
Support Neovim 0.11 and Python 3.10. LSP warnings fail CI.

## Test ownership

- Python integration fixtures supply a temporary `python3` kernelspec. Allow
  60–120 seconds for kernel startup.
- Shared Lua fake ownership lives in `tests/helpers/bridge.lua`.
  Specs own cleanup of their buffers/windows/files and any additional patches.
- Python subprocess ownership lives in `python/tests/support.py`; reuse the
  `bridge`/`kernel` fixtures in `python/tests/conftest.py` for cleanup and reader
  health checks.

## Implementation constraints

- Extend the language registry with `require("jove.lang").register(id, spec)`.
  Cache the resolved id in `state.lang`. Only attach configured LSP servers;
  never infer `cmd` or `root_dir`.
- Declare per-buffer slots on `jove.BufferState` so LuaLS can follow their types.
- Use `vim.ui.img` for native PNGs. Use text or a placeholder for unsupported
  images; do not add a snacks.nvim fallback.
- Keep the Python package unversioned. The plugin uses git tags.
- Keep terminal escape handling in `ansi.lua`: `strip` removes sequences,
  `cr_concat` folds carriage returns, and `parse` maps SGR codes to highlights.

## Conventions and gotchas

- Lua: stylua with 100-col width, 2-space indent, double quotes. EmmyLua
  annotations (`---@class jove.*`, `---@param`, `---@return`) on all public
  functions; modules follow the `local M = {} ... return M` pattern.
- Modules expose `_`-prefixed fields/functions as test seams (e.g.
  `bridge._impl` lets specs inject fake `jobstart`/`jobsend`/`jobstop`;
  `init._reset_shim_state`). Timing knobs like `M.respawn_backoff_ms` and
  `M.ready_timeout_ms` are module-level so tests can shorten them. Do not use
  these outside tests.
- Test specs use mini.test: `MiniTest.new_set` with hooks, nested sets by
  topic, named `<module>_spec.lua` (`<module>_e2e_spec.lua` for cross-process
  flows); component specs inject fake jobs at `bridge_mod._impl`.
- Front matter (`# ---` fenced jupytext header, comment leader per language)
  is stripped from the buffer on read and restored on write (`buffer.lua`
  `split_front`); cell markers are `<comment> %%` (e.g. `# %%` for
  python/julia/r, `// %%` for javascript/typescript) and concealed when
  `ui.conceal_headers` is on.
- Wire protocol details that matter: output events can arrive after the
  execute reply (10s late-iopub grace in the sidecar); each execution gets a
  unique wire key so reruns invalidate the previous run's output routing;
  binary MIME payloads are base64; stream text may carry ANSI SGR codes
  (e.g. Keras 3 `model.summary()`) which `ansi.parse` renders as highlight
  groups, while error tracebacks are stripped; persistence keeps the raw
  bytes either way.
- The Python bridge deliberately uses threads only (main + one poll worker +
  writer), no asyncio.
- Follow the [config and action checklist](CONTRIBUTING.md#making-changes).
- jove conflicts with `jupytext.nvim` by design (both register
  `BufReadCmd *.ipynb`); the conflict check lives in `plugin/jove.lua` and
  `health.lua`.
- `doc/jove.txt` is generated from README.md by panvimdoc (on README changes
  to `main` and after each release); do not hand-edit it.
