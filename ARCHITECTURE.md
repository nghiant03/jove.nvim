# jove.nvim Architecture

- **The Neovim plugin (Lua, `lua/jove/`)** — owns buffer editing, cell
  bookkeeping, configuration, execution orchestration, and output rendering.
- **The Python sidecar (`python/jove_bridge/`)** — a stdio JSON-lines server
  that owns exactly one Jupyter kernel per notebook, launched on demand by the
  Lua client (`lua/jove/bridge.lua` via `lua/jove/kernel.lua`).

```
Neovim (Lua plugin)  --JSON lines over stdio-->  python -m jove_bridge  --ZMQ-->  Jupyter kernel
```

## Functional Areas

### 1. Entry, config, and commands (Lua)

- `plugin/jove.lua` — startup entry; registers `BufReadCmd`/`BufWriteCmd`/
  `FileChangedShell` autocommands on `*.ipynb` and all `:Jove*` commands.
  Detects conflicts with `jupytext.nvim`.
- `lua/jove/init.lua` — `require("jove").setup`; the single config owner
  (`M.config`, `KNOWN_KEYS`). Keymaps are `<Plug>`-only in `keymaps.lua`.
- `lua/jove/commands.lua`, `lua/jove/keymaps.lua` — user commands and keymaps.
- `lua/jove/health.lua` — `:checkhealth` reporting.

### 2. Buffer, conversion, and persistence (Lua)

- `lua/jove/buffer.lua` — read/write/reload handlers; strips/restores the
  jupytext front matter (`# ---` fenced header) and schedules completion
  bookkeeping onto the main loop.
- `lua/jove/convert.lua` — async `.ipynb` <-> text conversion via the
  `jupytext` CLI.
- `lua/jove/cell.lua` — cell splitting/merging around `# %%`-style markers.
- `lua/jove/persist.lua` — merges session outputs into the `.ipynb` JSON on
  write and replays them on read; outputs are matched to cells by **content
  hash** (jupytext round-trips drop cell ids).
- `lua/jove/lang.lua` — language registry mapping kernelspec language ->
  filetype, jupytext stem, comment leader, known LSP servers.
- `lua/jove/state.lua` — per-buffer state registry (`state.get(buf)`), cleaned
  up on `BufWipeout`; other modules attach slots (`cells`, `kernel`, `exec`,
  `outputs`, `front_matter`).

### 3. Execution and kernel management (Lua)

- `lua/jove/execute.lua` — runs cells through the kernel, tracks the current
  run's wire key so reruns invalidate previous output routing.
- `lua/jove/kernel.lua` — one bridge handle (one sidecar process, one kernel)
  per buffer.
- `lua/jove/bridge.lua` — JSON-lines client to `python -m jove_bridge`.

### 4. Output rendering (Lua)

- `lua/jove/output/init.lua` — output storage and inline extmark placement.
- `lua/jove/output/render.lua` — pure chunks-to-virt_lines pipeline.
- `lua/jove/output/float.lua` — full-output float viewer.
- `lua/jove/mime.lua`, `lua/jove/ansi.lua` — MIME bundle handling and ANSI SGR
  parsing (stream events are stateful across events; error tracebacks are
  stripped, raw bytes persisted either way).
- `lua/jove/webview/` — terminal-browser webview for rich HTML/MIME outputs:
  `init.lua` (entry) delegates to `document.lua` (MIME-to-HTML rendering),
  `session.lua`/`transport.lua` (terminal-buffer lifecycle), `kitty.lua`
  (Kitty graphics protocol relay), `impl.lua` (test seam).
- `lua/jove/ui/` — `sidebar.lua` (single tabbed pane: variables, kernel info,
  TOC; number keys switch tabs), `panel.lua`, `win.lua`, `chrome.lua`,
  `vars.lua`, `image.lua` (PNG rendering via `vim.ui.img` only), and `image/native.lua` (native sizing, row reservation, and
  screen-position lifecycle).
- `lua/jove/toc.lua` — table-of-contents support for the sidebar.
- `lua/jove/lsp.lua` — opt-in LSP auto-attach; only starts servers with an
  existing `vim.lsp.config` entry.

### 5. Python sidecar (`python/jove_bridge/`)

- `__main__.py` — the envelope loop: reads JSON-lines requests on stdin,
  dispatches to the session, and writes replies through a bounded writer
  queue (`send`, `send_event`, `send_error`). Handles signals and stdin-EOF
  shutdown. Threads only (main + one poll worker + writer); no asyncio.
- `session.py` — `BridgeSession`: method dispatch (`dispatch`), kernel
  lifecycle (`start_kernel`, `_probe_ready`, `restart`, `shutdown_kernel`),
  shell-channel request submission (`execute`, `inspect`, `complete`,
  `variables` all funnel through `_submit_shell` -> `require_client`), and
  iopub/shell routing (`poll_forever` -> `_handle_iopub` / `_handle_shell`)
  with a 10-second late-iopub grace window.
- `kernel.py` — `KernelController`: a thin `jupyter_client` wrapper
  (`start`, `shutdown`, `interrupt`, `restart`, `list_kernelspecs`) raising
  `KernelError(code, msg)`; `_kill_quiet` is the last-resort process
  reaper used by every shutdown path.

## Notebook and kernel operations

- **Read:** `BufReadCmd` starts async conversion with jupytext. The buffer
  handler removes the front matter, indexes cells, and imports saved outputs.
- **Write:** `BufWriteCmd` restores the front matter and starts conversion.
  After conversion, the handler exports live outputs by content hash if
  `auto_export_outputs` is enabled and no newer write is pending.
- **Start a kernel:** `_handle_line` passes the request to `BridgeSession.dispatch`.
  `KernelController.start` checks for the requested kernelspec. The session
  probes readiness before replying. Failed starts and shutdown on signal or
  stdin EOF share the same cleanup path, with `_kill_quiet` as a last resort.
- **Execute a cell:** `execute.lua` sends the request through the buffer's
  bridge. The session submits it on the shell channel through `_submit_shell`
  and `require_client`, as it does for inspect, completion, and variables.
  Output arrives on iopub; the Lua client routes it by run key to inline
  virtual lines or the webview.
- **Handle kernel death:** the poll worker checks liveness. `_fail_pending`
  fails outstanding requests once; `_emit_error_output` sends an error the
  Lua client can display.

See [Tests and checks](CONTRIBUTING.md#tests-and-checks) for test tiers and commands.

## Architecture Diagram

```mermaid
flowchart TB
    subgraph nvim["Neovim (Lua plugin)"]
        entry["Entry & Config<br/>plugin/jove.lua<br/>init.lua, commands.lua,<br/>keymaps.lua, health.lua"]
        buf["Buffer & Persistence<br/>buffer.lua, convert.lua, cell.lua,<br/>persist.lua, lang.lua, state.lua"]
        exec["Execution & Kernel<br/>execute.lua, kernel.lua, bridge.lua"]
        render["Output Rendering<br/>output/, mime.lua, ansi.lua"]
        webview["Webview<br/>webview/ (document, session,<br/>transport, kitty)"]
        ui["UI<br/>ui/sidebar.lua + tabs<br/>(vars, kernel info, TOC)<br/>toc.lua, lsp.lua"]
        state[("state.lua<br/>per-buffer registry")]

        entry --> buf
        entry --> exec
        buf --> state
        exec --> state
        exec --> render
        render --> webview
        render --> state
        ui --> state
    end

    subgraph bridge["python/jove_bridge (Python sidecar, one process per notebook)"]
        main["__main__.py<br/>envelope loop<br/>_handle_line, send, main"]
        session["session.py<br/>BridgeSession<br/>dispatch, poll_forever,<br/>_handle_iopub, _handle_shell"]
        kernelctl["kernel.py<br/>KernelController<br/>start, shutdown, interrupt,<br/>list_kernelspecs, _kill_quiet"]
    end

    jupyter["Jupyter kernel<br/>(jupyter_client / ZMQ)"]

    exec -- "JSON lines over stdio" --> main
    main --> session
    session --> kernelctl
    kernelctl -- "ZMQ channels" --> jupyter
    jupyter -- "iopub events (10s late grace)" --> session
    session -- "replies / events" --> main
    main -- "stdout JSON lines" --> exec
```

The Lua arrows show module ownership rather than individual calls. On the
Python side, a dedicated poll worker reads output, so events can arrive after
the execute reply. Neovim drops the buffer's state on `BufWipeout`.
