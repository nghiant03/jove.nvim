# jove.nvim

> **Jupyter notebooks, edited natively in Neovim.**
> *Jove — /dʒoʊv/, as in Jupiter.*

<!-- panvimdoc-ignore-start -->

<p align="center">
    <img src="assets/Jove.svg" alt="Jove logo: a green j with an orange orbital dot on a purple background" width="256" height="256">
</p>

<p align="center">
    <a href="https://github.com/nghiant03/jove.nvim/actions/workflows/ci.yml"><img src="https://github.com/nghiant03/jove.nvim/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
    <a href="https://neovim.io"><img src="https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&amp;logoColor=white" alt="Neovim 0.11+"></a>
    <a href="https://jupyter.org"><img src="https://img.shields.io/badge/Jupyter-.ipynb-F37626?logo=jupyter&amp;logoColor=white" alt="Jupyter .ipynb"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
</p>

<!-- panvimdoc-ignore-end -->

> [!warning]
> Jove is experimental and breaking changes are frequent. Pin a version or read
> the release notes before updating.

## Features

<!-- panvimdoc-ignore-start-->

<p align="center">
    <video src="https://github.com/user-attachments/assets/491dc408-b50a-44ab-8490-66d1763efbab" controls muted loop></video> 
</p>

<!--panvimdoc-ignore-end-->

- Open notebooks as ordinary Neovim buffers and use LSP, Tree-sitter, and Git tools.
- Run cells with a Jupyter kernel managed by Jove's Python bridge.
- See each cell's execution state, count, and elapsed time alongside its text,
  tables, tracebacks, and images.
- Open interactive output in a [webview](#webview-interaction).
- Use cell borders, text objects, and motions to select and navigate cells.
- Inspect variables, browse the table of contents, and check kernel info in the sidebar.

## Requirements

- Neovim ≥ 0.11.
- [`jupytext`](https://github.com/mwouts/jupytext)
- A Python interpreter with `jupyter_client` and `ipykernel` installed.
- Neovim ≥ 0.13 and a terminal with Kitty graphics support (optional): Native PNG image rendering via `vim.ui.img`.
- [`terminal-browser`](https://github.com/zenbu-labs/terminal-browser) (optional): Interactive web element rendering.

Run `:checkhealth jove` to verify the requirements

## Installation

> [!important]
> **Do not** load `jupytext.nvim` with jove since both register `BufReadCmd`
> on `*.ipynb`. Jove detects it and refuses to register its handlers with a
> warning.

<details open>
<summary>lazy.nvim (recommended)</summary>

```lua
{
  "nghiant03/jove.nvim",
  version = "v*",
  lazy = false,
  opts = {
    auto_kernel = true,
  },
}
```

</details>

<details>
<summary>vim.pack</summary>

Add this to your `init.lua`:

```lua
vim.pack.add({
  {
    src = "https://github.com/nghiant03/jove.nvim",
    version = vim.version.range("v*"), -- track latest stable tag
  },
})
require("jove").setup({
  auto_kernel = true,
})
```

</details>

### Python environment

Jove looks for the bridge's Python interpreter in this order:

1. `$CONDA_PREFIX/bin/python` (active conda env)
2. `$VIRTUAL_ENV/bin/python` (active virtualenv)
3. `g:python3_host_prog` (Neovim's configured Python host)
4. your configured `bridge_python` value (default `"python3"`)

If you launch Neovim from outside the environment that has the Jupyter
stack, set the fallback explicitly:

```lua
opts = {
  bridge_python = "/home/you/envs/jupyter/bin/python",
}
```

## Configuration

Full option list with defaults:

```lua
require("jove").setup({
  jupytext = "jupytext",        -- path to the jupytext binary
  bridge_python = "python3",    -- fallback Python for the kernel helper
  auto_kernel = true,           -- start kernel automatically on open
  auto_import_outputs = true,   -- render persisted outputs on open/reload
  auto_export_outputs = true,   -- merge session outputs into the notebook on save
  persist_exec_counts = true,   -- persist kernel execution counts into the notebook
  elapsed = true,               -- show per-cell elapsed execution time
  auto_reload = false,          -- auto-reload when the notebook changes on disk
  cell_motions = true,          -- map cell motions
  signs = {
    queued = "…",               -- gutter sign: queued for execution
    running = "▶",              -- gutter sign: currently running
    ok = "✓",                   -- gutter sign: finished successfully
    error = "✗",                -- gutter sign: finished with an error
  },
  output = {
    max_lines = 50,             -- inline output truncation limit
    images = true,              -- render PNGs when native image support is available
    image_max_width = 80,       -- cap rendered image width in terminal cells
    image_max_height = 40,      -- cap rendered image height in terminal cells
    header = true,              -- draw the Output top frame
    guide = "▎ ",               -- per-line inner output rail
    inside_border = false,      -- render output inside the cell border instead of its own bordered block below it
    hl = nil,                   -- output background tint
  },
  variables = {
    auto_refresh = true,        -- refresh the variables inspector on idle
    size = 0.25,                -- sidebar size as a fraction of the screen
  },
  ui = {
    conceal_headers = true,     -- conceal cell headers
    active_cell = true,         -- highlight the active cell
    exec_counts = true,         -- show per-cell execution counts
    elapsed = true,             -- show per-cell elapsed time
    borders = true,             -- draw a closing line below each cell
    border_hl = nil,            -- cell border highlight
    window_mode = "vsplit",     -- all Jove viewers: "vsplit" (right), "hsplit" (below), or "float"
    window_overrides = {},       -- optional per-view modes: sidebar, output, inspect, webview
  },
  lsp = {
    auto_attach = false,        -- start the servers in `servers` on notebook open
    servers = {},               -- language id to lsp server names,
  },
  webview = {
    enabled = true, 
    cmd = "terminal-browser",   -- terminal-browser binary
    renderer = "auto",          -- "auto", "terminal", or "browser"
    width = 0.5,                -- webview width in float/vsplit mode, as a fraction of the editor
    height = 0.5,               -- webview height in float/hsplit mode, as a fraction of the editor
  },
})
```

### Image backend migration

Jove renders PNG outputs with Neovim’s built-in `vim.ui.img` on Neovim 0.13+
when the terminal supports Kitty graphics. On older Neovim versions, in
unsupported terminals, or for JPEG outputs, Jove displays the bundled text
representation or a placeholder instead. Set `output.images = false` to turn
off image rendering.

Remove `output.image_backend` from your configuration. The legacy `"snacks"`
setting is deprecated and no longer enables a separate renderer. Jove does not
use snacks.nvim for images, so you can remove that dependency if you installed
it only for Jove.

### Window layout

The sidebar, output viewer, variable details, and webview all open in a
right-hand split by default. Set `ui.window_mode` to `"float"` or `"hsplit"`
to change the default for all of them. Override individual views when needed:

```lua
require("jove").setup({
  ui = {
    window_mode = "vsplit",
    window_overrides = {
      output = "hsplit",
      inspect = "float",
      webview = "float",
    },
  },
})
```

### Webview interaction

`:Jove open-webview` runs `terminal-browser` in a terminal buffer and enters
Terminal mode automatically. With the default `webview.renderer = "auto"`,
the priority is `terminal` then `browser`.

> [!note]
> Hover events require Neovim's `mousemoveevent` option to be enabled.

> [!warning]
> Plotly and Vega renderers load JavaScript from CDNs, so they require network 
> access. With Plotly, emit its rich MIME bundle explicitly if your kernel 
> selects a different renderer:

```python
fig.show(renderer="plotly_mimetype")
```

> [!warning]
> Live `ipywidgets`, `FigureWidget`, and Python callbacks require a widget manager
> and kernel comms, which are not yet supported. 

## Languages and LSP

Built-in languages:

| Language | Filetype | Cell marker | Known servers | Variable inspector |
|---|---|---|---|---|
| Python | `python` | `# %%` | pyright, basedpyright, ruff | IPython kernel |
| Julia | `julia` | `# %%` | julials | IJulia |
| R | `r` | `# %%` | r_language_server | IRkernel |
| JavaScript | `javascript` | `// %%` | ts_ls | Not supported |
| TypeScript | `typescript` | `// %%` | ts_ls | Not supported |

Unknown languages fall back to Python conventions. Register
more yourself:

```lua
require("jove.lang").register("scala", { fmt = "scala", comment = "//", servers = { "metals" } })
```

Because the buffer carries the language's real filetype, any LSP server you
have configured  attaches to notebook buffers automatically. If you prefer 
jove to start the servers for you:

```lua
opts = {
  lsp = {
    auto_attach = true,
    servers = { python = { "pyright" }, javascript = { "ts_ls" } },
  },
}
```

## Usage

Open the [notebook tour](assets/Example.ipynb) in Neovim to try running cells,
viewing inline output, and interrupting a running cell.

### Commands


| Command | Action |
|---|---|
| `:Jove run-cell` | Run current notebook cell |
| `:Jove run-above` | Run all notebook cells above the cursor |
| `:Jove run-all` | Run all notebook cells |
| `:Jove run-selection` | Run the visual selection as one unit |
| `:Jove run-cell-and-advance` | Run the current cell and jump to the next |
| `:Jove next-cell` | Jump to next notebook cell |
| `:Jove prev-cell` | Jump to previous notebook cell |
| `:Jove new-cell [code\|markdown]` | Insert a new cell below the current one |
| `:Jove goto-running-cell` | Jump to the currently executing cell |
| `:Jove toggle-follow-running` | Toggle following the currently executing cell with the cursor |
| `:Jove init-kernel` | Start a kernel for the current notebook |
| `:Jove select-kernel` | Pick a kernelspec for the current notebook (replaces running kernel) |
| `:Jove interrupt` | Interrupt the running execution |
| `:Jove restart-kernel` | Restart the current notebook kernel |
| `:Jove shutdown-kernel` | Shut down the current notebook kernel and bridge |
| `:Jove toggle-output` | Show/hide rendered outputs of the current cell |
| `:Jove open-output` | Open the current cell's outputs in a viewer |
| `:Jove open-webview` | Open the current cell's rich output in an interactive terminal-browser webview |
| `:Jove clear-output` | Clear outputs of the current cell |
| `:Jove clear-outputs` | Clear all rendered outputs in this buffer |
| `:Jove reload` | Reload the current notebook buffer from disk |
| `:Jove sidebar` | Toggle the sidebar (variables, kernel info, table of contents) |

### Keymaps and motions

On jove buffers:

- `ic` / `ac` cell text-objects (operator-pending and visual modes): always
  on, no extra plugin needed.
- `[c` / `]c` cell motions (normal mode): on by default, disable with
  `cell_motions = false`. 

To run cells with your own keys, bind the buffer-local `<Plug>` mappings:

```lua
vim.keymap.set("n", "<leader>x", "<Plug>(JoveRunCell)", { desc = "Run cell" })
vim.keymap.set("n", "<leader>X", "<Plug>(JoveRunCellAndAdvance)", { desc = "Run cell, advance" })
vim.keymap.set("x", "<leader>xx", "<Plug>(JoveRunSelection)", { desc = "Run selection" })
vim.keymap.set("n", "<leader>c", "<Plug>(JoveNewCell)", { desc = "New cell below" })
vim.keymap.set("n", "<leader>j", "<Plug>(JoveGotoRunningCell)", { desc = "Go to running cell" })
vim.keymap.set("n", "<leader>J", "<Plug>(JoveToggleFollowRunning)", { desc = "Follow running cell" })
```

Available `<Plug>` mappings:

| Mapping | Action |
|---|---|
| `<Plug>(JoveRunCell)` | Run current notebook cell |
| `<Plug>(JoveRunAbove)` | Run all notebook cells above the cursor |
| `<Plug>(JoveRunAll)` | Run all notebook cells |
| `<Plug>(JoveRunSelection)` | Run the visual selection as one unit (visual mode) |
| `<Plug>(JoveRunCellAndAdvance)` | Run the current cell and jump to the next |
| `<Plug>(JoveNextCell)` | Jump to next notebook cell |
| `<Plug>(JovePrevCell)` | Jump to previous notebook cell |
| `<Plug>(JoveNewCell)` | Insert a new cell below the current one |
| `<Plug>(JoveGotoRunningCell)` | Jump to the currently executing cell |
| `<Plug>(JoveToggleFollowRunning)` | Toggle following the currently executing cell |

## Contributing

For development setup, tests, and bug reports, see the [contributor guide](CONTRIBUTING.md).
The [architecture guide](ARCHITECTURE.md) explains how the Lua plugin and Python bridge run cells and display output.

## Acknowledgements

- [jupytext](https://github.com/mwouts/jupytext): a tool for converting
  Jupyter notebooks to and from script files.
- [molten-nvim](https://github.com/benlubas/molten-nvim): a Neovim plugin for
  running Jupyter kernels and rendering output inline.
- [jupynium.nvim](https://github.com/kiyoon/jupynium.nvim): a Neovim plugin
  that syncs a buffer to a Jupyter notebook in the browser.
- [jupytext.vim](https://github.com/goerz/jupytext.vim): a Vim plugin for
  editing Jupyter notebooks as scripts via jupytext.
- [terminal-browser](https://github.com/zenbu-labs/terminal-browser): a tool
  for viewing web content from the terminal.
