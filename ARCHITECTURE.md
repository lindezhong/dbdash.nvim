# Architecture

How dbdash.nvim is put together: where data comes from, how it reaches the screen, and
which module owns what. User documentation is `:help dbdash`; this file is for people
changing the code. Diagrams name modules under `lua/dbdash/`.

## Overview

A dashboard is a YAML config. Loading it checks everything that can be known before
running; its realm (the config's `runtimepath`: its directories, then Neovim's) is where
its drivers, chart types, validators and Lua modules are found. Each panel then runs its
data source; every result goes through the same consumer (`query.transform`, the rows
check) into the panel's state, which holds all there is to know about the panel (its
status and its data) and is sent whole to whoever listens. The dashboard sums its panels'
states. Commit writes what is shown into the dashboard's document (a DOM); a view draws
that document the way a browser renders a page: style, layout, paint, composite, into a
Neovim buffer.

Input goes back the way a browser's does. A key at the cursor goes to events: it hit-tests
the element there against the regions painting recorded and finds the key sheets' first
rule of that key that matches from it up; the rule's action is an `action` event,
dispatched at the element (capture from the root down to it, then bubble back up) to the
actions that listen on it and its ancestors, which call commands: setting arguments (a
drilldown, a page, a filter: the panels query again), opening a dashboard, a dialog (an
edit, a confirmation, a tooltip), a command, or writing (a table's edits, a form): the
panel writes through db.write on its connection, then queries again. What a viewer changed
in the view (sorting, folding, hidden series) is the document's view state, which sessions
keep with the arguments.

Each box is a module; what happens between them is an event, a call or a lookup in the
dashboard's realm (one per dashboard). The sections below draw each part in detail.

```
══ name ══►  an event          ──►  a call          ┄┄►  a lookup in the dashboard's realm

┌──────────────────┐              ┌──────────────────────────┐
│ Neovim           │─── calls ───►│ view/dashboard           │
│ plugin/dbdash.lua│ buffer read, │ start · attach · frames  │
│                  │ visibility,  │ args_ui · dialogs · trust│
│                  │ resize,      │ session: args, view state│
│                  │ cursor moved,│                          │
└──────────────────┘ exit         │                          │◄─a frame, a dialog──────────────┐
 │                                └──────────────────────────┘                                 │
 │ ColorScheme                        │       ▲     ║   │                                      │
 │                             start, │       ║     ║   │                                      │
 │                              stop  │stopped║     ╚═══┼══════dashboard:error═════════════════┼═╣
 │                                    ▼       ║         │                                      │ ║
 │  ┌──────────────────────────────────────────────┐    │                                      │ ║
 │  │ dashboard (init): prepare ·                  │════┼═started / stopped════════════════════┼═╣
 │  │ create · stop · freeze_all                   │◄───┼─open: start, stop────────────────────┼┐║
 │  └──────────────────────────────────────────────┘    │                                      ││║
 │      │1 read,          │             │       │ 3 new │pause, resume                         ││║
 │      ▼4 validate       ▼2 check      │       └───────┼───────────────▼                      ││║
 │  ┌────────────┐  ┌────────────────┐  │               │         ┌────────────────┐           ││║
 │  │ config     │  │ trust          │  │               │         │ realm: one per │           ││║
 │  │ structure, │  │ asks once: the │  │5 create       │         │ dashboard: its │           ││║
 │  │ validators │  │ config's Lua,  │  │               │         │ dirs, then     │           ││║
 │  │ imports    │  │ its dirs       │  │               │         │ Neovim's rtp   │           ││║
 │  └────────────┘  └────────────────┘  │               │         └────────────────┘           ││║
 │        ┆                             │               │                    ▲                 ││║
 │        └┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┼┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┼┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┤                 ││║
 │                                      │         ┌─────┼─args/restart/write─┼────────────────┐││║
 │                                      ▼         ▼     ▼                    ┆                │││║
 │  ┌──────────────────────────────────────────────────────┐                 ┆                │││║
 │  │ Dashboard: Dashboard.state (the sum of its panels'), │                 ┆                │││║
 │  │ its arguments, pause, resume; groups, repeat, hidden │                 ┆ ┌─────────────┐│││║
 │  │ ══ dashboard:args ══► the clock, Panel, commit       │ dashboard:state ┆ │ view/sidebar││││║
 │╔═│ ══ dashboard:hidden / shown ══► Panel                │═════════════════╪►│ the marks   ││││║
 │║ └──────────────────────────────────────────────────────┘                 ┆ └─────────────┘│││║
 │║      ║                          ║             ▲                          ┆                │││║
 │║      ║args                      ║args, hidden,║panel:state               ┆                │││║
 │║      ║                          ║shown        ║                          ┆                │││║
 │║      ║                          ║       ┌─────╫───────write──────────────┼────────┐       │││║
 │║      ▼                          ▼       ▼     ║                          ┆        │       │││║
 │║ ┌──────────┐              ┌────────────────────┐        ┌─────────────┐  ┆        │       │││║
 │║ │ the clock│═panel:tick══►│ Panel (+ Run):     │db.run─►│ db: db.run, │  ┆  ┌─────┴──────┐│││║
 │║ │ timer.lua│              │ the consumer;      │write──►│ db.write;   │  ┆  │ commands   ││││║
 │║ │ uv timer,│◄═panel:state═│ its writes, count  │◄─emit──│ the producer│  ┆  │ :DbDash*,  ├┘││║
 │║ │ deadlines│              │ queue → consume:   │        │ pull: loop, │  ┆  │ what the   ├─┼┘║
 │║ └──────────┘              │ query.transform,   │report─►│ wait_tick,  │  ┆  │ actions    │ │ ║
 │║      ║                    │ rows → result set  │        │ query, emit │  ┆┌►│ call       │ │ ║
 │║      ║                    │ → settle → state   │        │ push:       │  ┆│ └────────────┘ │ ║
 │║      ║                    └────────────────────┘        │ produce     │  ┆│                │ ║
 │║      ║                        ▼renders    ║             │ driver      │┄┄┤│                │ ║
 │║      ║        ┌──────────────────┐        ║             └─────────────┘  ┆│                │ ║
 │║      ║        │ template, Lua    │┄┄┄┄┄┄┄┄╫┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┼┄┄┄┄┄┄┄┄┄┄┤│                │ ║
 │║      ║        │ Run:render, its  │        ║                   ▼calls     ┆│                │ ║
 │║      ║        │ require          │        ║             ┌──────────────┐ ┆│                │ ║
 │║      ║        └──────────────────┘        ║             │ drivers      │ ┆│                │ ║
 │║      ║panel:tick                          ║panel:state, │ net/, crypto/│ ┆│                │ ║
 │║      ║                                    ║skipped,     │              │ ┆│                │ ║
 │║      ║                                    ║cancelled    └──────────────┘ ┆│                │ ║
 │║      ║                                    ║                              ┆│     errors     │ ║
 │║      ║    ╔══════════════════╦════════════╩╦═══════════════╦═════════════╪╪════════════════┼═╣
 │║      ▼    ▼                  ▼             ▼               ▼             ┆│                │ ║
 │║ ┌────────────────────┐  ┌──────────┐  ┌──────────┐  ┌──────────────┐     ┆│                │ ║
 │║ │ commit: the one    │  │ history  │  │ track    │  │ thresholds   │═════╪╪panel:threshold═┼═╣
 │╚►│ writer of what is  │  │          │  │          │  │              │     ┆│                │ ║
 │  │ shown              │  └──────────┘  └──────────┘  └──────────────┘     ┆│                │ ║
 │  │                    │                                                   ┆│                │ ║
 │  └────────────────────┘                                                   ┆│                │ ║
 │            │writes                                                        ┆│                │ ║
 │            ▼                                                              ┆│                │ ║
 │  ┌────────────────────────────────────────────────────────────────────┐   ┆│                │ ║
 │  │ document (dom): nodes, dirty marks, version, view state; a frame   │───┼┼────────────────┘ ║
 │  │ sheets: UA (css/ua.lua + the types' style) < user < dashboard      │┄┄┄┤│                  ║
 │  │ < panel < :DbDashStyle; the types' properties; key sheets alike    │┄┄┄┤│                  ║
 │  │ listeners on its nodes run the actions (a type's, the root's):     │◄══╪╪═action═╗         ║
 │  │ they call commands: arguments, open, a dialog, a write             │───┼┘        ║         ║
 │  └────────────────────────────────────────────────────────────────────┘   ┆         ║         ║
 │      │the frame (view/dashboard): restyle                                 ┆  ┌──────╨───────┐ ║
 │      │                                                                    ┆  │ events: hit  │ ║
 ▼      ▼                                                                    ┆  │ test against │ ║
┌────────────┐      ┌──────────────┐      ┌────────────────────────┐         ┆  │ paint's      │ ║
│ css, hl    │      │ layout       │raster│ render: the chart type,│         ┆  │ regions; the │ ║
│ cascade    │─────►│ the grid     │─────►│ its renderers          │┄┄┄┄┄┄┄┄┄┘  │ key sheets'  │ ║
│ key sheets │      │              │      │ read columns' roles    │        ┌──►│ rule; focus  │ ║
└────────────┘      └──────────────┘      │ of the result set      │        │   └──────────────┘ ║
                            │             └────────────────────────┘        │key,                ║
                            ▼                                               │cursor              ▼
                    ┌──────────────┐    ┌────────────┐    ┌─────────────────┴┐    ┌────────────────┐
                    │ paint: the   │───►│ compositor │───►│ view/buffer      │    │ view/notifier  │
                    │ layers, boxes│    │ into lines │    │ lines, extmarks; │    │ "dbdash: " ... │
                    │ hit regions  │    │            │    │ the sheets' keys │    │                │
                    └──────────────┘    └────────────┘    └──────────────────┘    └────────────────┘
```

| Event | Told by | Listeners |
|---|---|---|
| `panel:tick` | the clock | Panel, commit |
| `panel:state` | Panel | the clock, Dashboard, history, track, thresholds, notifier, commit |
| `panel:skipped` / `panel:cancelled` | Panel | history |
| `panel:threshold` | thresholds | view/notifier |
| `table:staged` | dashboard/edits | view/edits |
| `panel:hold` / `panel:release` | view/edits (a holder) | Panel |
| `panel:refresh_blocked` | Panel | view/edits (the holder) |
| `dashboard:args` | Dashboard | the clock, Panel, commit |
| `dashboard:hidden` / `shown` | Dashboard | Panel (its state; commit follows its `panel:state`) |
| `dashboard:state` | Dashboard | view/sidebar |
| `dashboard:started` / `stopped` | dashboard (init) | notifier; `stopped`: view/dashboard too |
| `dashboard:error` | view/dashboard | view/notifier |
| `action` | events (a key of the key sheets at the cursor: the first rule that matches from the target up) | the rule's action: a chart type's, a command, setting arguments, opening a dashboard, a write, a dialog |

Input, from a key to what it does (the main diagram's events and dom boxes):

```
┌──────────────┐  key   ┌─────────────────────┐ action ┌─────────────────────────────────────┐
│ view/buffer  │───────►│ events              │═══════►│ document (dom), at the target: the  │
│ the sheets'  │        │ hit test: the       │        │ capture listeners from the root     │
│ keys, mapped │        │ regions painting    │        │ down, its own, then the bubble ones │
│ once; the    │        │ recorded; none in   │        │ back up; the action's listeners run │
│ accesskeys   │        │ an inert element;   │        │ it, and one may stop it             │
│ first; no    │        │ the rule: css/keys  │        └─────────────────────────────────────┘
│ action: Vim's│        │ (from the target    │                │ listeners, added when the
│ own key      │        │ up); the focus      │                │ document is built
└──────────────┘        │ (:focus), the <Tab> │                │
                        │ order (tabindex)    │                │
                        └─────────────────────┘                │
                                   ▲cursor moved               │
                                   │(view/dashboard.on_cursor) │
                                                               ▼
                        ┌───────────────────────────────────────────────────────────────────┐
                        │ actions                                                           │
                        │ a chart type's, on its chart's node (init.lua `actions`): edit,   │
                        │ delete_row, next_page, filter, submit, toggle, zoom, ...          │
                        │ the document's, on its root: refresh, describe, export, tooltip,  │
                        │ focus_next, focus_prev, set (arguments), open (a dashboard), url  │
                        └───────────────────────────────────────────────────────────────────┘
                                                               │ calls
                                                               ▼
                        ┌───────────────────────────────────────────────────────────────────┐
                        │ commands: the :DbDash* commands, and what the actions call        │
                        └───────────────────────────────────────────────────────────────────┘
                          │set args       │write             │dialog          │open
                          ▼               ▼                  ▼                ▼
                        Dashboard:      Panel: db.write    view/dialog:     dashboard (init):
                        arguments, the  on its             a document of    start
                        panels query    connection, then   its own, its
                        again           it queries again   sheet and keys
```

## Layers

A module requires modules of its own layer or below, never above, and no module requires
itself through others. `tests/test_layers.lua` checks both.

```
UI and entry   init · commands · view/* · events (DOM events) · inspect · health
application    dashboard/* · config (+ config/validators) · trust · metadata
               · options · session · export
drawing        layout · paint · render · compositor        (one way: layout uses paint,
                                                             paint uses render)
               columns (a panel's columns: what drawing and editing read of a result)
components     args · template · db · css · dom
protocols      net (+ tls) · crypto · yaml
utilities      util/* (+ util/realm: a dashboard's search path)
```

Rules that keep it so:

- Lower layers do not read setup's options. `options.set()` hands them what they use:
  `db/defaults` (timeouts, max rows, the longest push item), the user style sheet
  (`css.user_style`), the tick algorithm and user implementations (`render.registry`). -
  The model never requires a view. It tells the rest through events (each dashboard's
  `d.events`, and `dashboard/events.lua` for all of them) and through its document (a
  change asks its view for a frame). - Hooks the entry module wires for lower layers: the
  trust prompt's View float (`trust.viewer`), the report of a failing event listener
  (`util/emitter.on_error` → `view/notifier`) and the key sheets' global actions (events/
  → `commands`). - A chart type's actions get what they may do from their event
  (`ev.dashboard`: the functions of `commands.lua`: set arguments, write through the
  panel, open a dialog): render requires nothing above it. Another a higher layer sets
  itself: `template/filters` gives the dialects its JSON of template values
  (`db/dialect.json`). - `plugin/dbdash.lua` forwards Neovim's events to the view: reading
  a dbdash:// buffer (`on_read`), visibility (`update_visibility`), closed windows,
  resizes, cursor moves (the focus) and exiting (`on_exit`); a new colorscheme only makes
  the highlight groups again (`css/hl.lua`). The view calls the model when it is concerned
  (`d:pause()`, `d:resume()`, `dashboard.stop`).

## Startup and configuration

```
:DbDashStart file.yaml / the sidebar / require("dbdash").start()
  └ view/dashboard.start                         the UI side
      ├ dashboard.prepare(path, tokens)          dashboard/init.lua
      │   ├ config.read                          the only reader of config files; runs no code
      │   │   ├ yaml.parse_file                  every value knows its line
      │   │   ├ the structure                    config.lua: the panels and their groups (a
      │   │   │                                  config without `panels:` is its only one),
      │   │   │                                  the top-level defaults merged into each;
      │   │   │                                  sheets, templates and embedded dashboards
      │   │   │                                  read in (config/include.lua)
      │   │   └ runtimepath                      its directories (relative to the file,
      │   │                                      ~, dir/* one level; each with a lua/)
      │   ├ trust.check                          one question for all the code it would run
      │   │                                      (unless trust.required says no): the
      │   │                                      config's Lua and curl -c, found in the
      │   │                                      structure, and each runtimepath directory
      │   │                                      not trusted yet or changed
      │   ├ realm.new(dirs, hashes)              the dashboard's realm (Realms): its
      │   │                                      directories, then Neovim's runtimepath
      │   ├ config.validate(cfg, realm)          the validators: validators.list(realm),
      │   │                                      every lua/dbdash/**/validate.lua on its
      │   │                                      path (realm:get_runtime_file), ordered by
      │   │                                      their `after`; each gets the whole config
      │   │       [css]        css/validate.lua        style sheets parse (their rules)
      │   │       [db]         db/validate.lua         each panel's database: its own or the
      │   │                                            top-level one; which driver (type or the
      │   │                                            URL's scheme), ${NAME}, password_cmd
      │   │       [args]       args/validate.lua       arguments: names, types, each once;
      │   │                                            what `args` holds in each panel, keys
      │   │       [dashboard]  dashboard/validate.lua  the top-level fields, each panel's query
      │   │                                            and show's common fields, intervals,
      │   │                                            refresh_hidden, the args_show line
      │   │                                            (after db, args)
      │   │       [chart]      render/validate.lua     show.type, renderer, canvas, palette
      │   │                                            names, thresholds, the values of
      │   │                                            registered properties in every sheet,
      │   │                                            each panel's columns for its chart
      │   │                                            type (columns.validate: p.columns)
      │   │                                            (after css, dashboard)
      │   │       [grid]       layout/validate.lua     the panels can be placed (after css,
      │   │                                            chart, dashboard)
      │   │       [db <name>]  db/drivers/<name>/validate.lua    its databases: the URL's
      │   │                                            form, database.options (after db)
      │   │       [chart <type>]  render/charts/<type>/validate.lua   its panels' show
      │   │                                            (after chart)
      │   │       → ctx:fail(path, msg): the error says the validator, the file and the line
      │   └ the command line's arguments
      ├ view/args_ui.ask_all                     missing required arguments
      ├ dashboard.create(path, cfg, state, restored)
      │   Dashboard.new: its realm (d.realm), events, clock, panels (a repeated one's
      │   copies: dashboard/repeat.lua), document (dashboard/document.lua, doc.realm),
      │   what is in view (dashboard/sections.lua) and subscribers (history, track,
      │   thresholds, commit); the session's argument values; event `dashboard:started`;
      │   Dashboard:start: commit, the clock, every source
      └ attach: the buffer, Document.on_update → a frame, the key actions, countdowns
```

The trust question comes before the validators because they may come from the config's
directories: running one is running that code. What the config itself runs is found in
its structure (a panel's URL scheme, its query, its descriptions, the templates they
import), so the question needs no validated config.

A config without `panels:` is a dashboard of one panel: once loaded, a config is always
its list of panels (`cfg.panels`, in order, those of groups too), and nothing after
loading asks how it was written. Groups are the tree around them (`cfg.tree`: entries,
`cfg.sections`: a group's id, title, `collapsed`, `hidden`, sheets, children): the
document is built from it (`dashboard > section > summary, panel, section`) and so is the
layout, nothing else reads it.

config.lua knows the structure only (where the panels are, the defaults they take): it
knows no field's meaning and no validator. A validator is a module's own: it has a name
(in its errors: `board.yaml:7:9: [chart] unknown chart type 'radar'`), what it checks, the
validators that run before it (`after`: one fills in what another reads, as [db] fills
in database.type), and validate(cfg, ctx): the whole config, of which it checks, and may
complete, its own part. Fields no validator reads are left alone.

Only what depends on templates is checked when it runs: the rendered curl command,
OpenAPI document or SQL.

A config may take parts from files (`config/include.lua`): `style` and `keys` name sheets
several dashboards share, or a list merged in order (as HTML's `<link rel=stylesheet>`);
an entry may be `use: file#name, with: {...}`, a template of that file with its slots
filled (as HTML's `<template>` and `<slot>`), or `embed: other.yaml`, another dashboard's
panels as a group with its defaults, sheets and arguments, its ids prefixed (as HTML's
`<iframe>`, but one document). They are read in while the structure is, before the trust
question and the validators: after loading a config holds its sheets and its panels
whole, and `cfg.included` lists the files, which trust hashes with the config. A file
that includes itself (through any chain) is an error.

Which panels a dashboard has can depend on its arguments: a panel with `repeat:
<argument>` is a copy per value (`dashboard/repeat.lua`: ids `<id>_N`, each seeing its
value as `args.<argument>`). The copies are made when the dashboard is, and again when
the arguments change and the copies differ (`Dashboard:sync_panels`, before the panels
restart): its panels and document are made again, each panel keeping its view state by
id, and `dashboard:rebuilt` tells the view to take the new document (its frames, keys).
What is shown depends on them too: `hidden` templates and closed groups put panels out
of view (`dashboard/sections.lua`: `[hidden]`, `section[open]`), and a panel out of view
neither fetches nor draws, as one of a hidden dashboard; one that never ran starts when
it comes into view.

## Realms

A realm is a search path: where a dashboard finds what may come from outside the plugin's
own code (its drivers, chart types, validators and the Lua modules its code requires).
There is one kind of realm, made one way, and it has Neovim's own two ways to find a
thing, on its path:

```
realm.new(dirs, hashes)        util/realm.lua
  its path = dirs ++ Neovim's 'runtimepath'
               │         └ the plugin, ~/.config/nvim, plugins: lua/... by Neovim's rules
               │           (nvim_get_runtime_file, the native require)
               └ the config's `runtimepath:`, in its order: lua/... only, read by the realm's
                 own loader, each file checked against the hash trusted for it, its modules
                 kept in the realm (not package.loaded)
  realm:get_runtime_file(pattern, all)   as nvim_get_runtime_file: the files that match
                                         (lua/dbdash/render/charts/*/init.lua, ...), in
                                         its order; it runs nothing
  realm:require(mod)                     as require: lua/<mod>.lua, lua/<mod>/init.lua;
                                         not in dirs: the native require
  the first found on the path wins: a config's own `bar` hides the built-in one, for it
  cached by its path: the same dirs (and the same 'runtimepath') are the same realm; a
  new 'runtimepath' finds them again
```

- A config without `runtimepath:`, the sidebar, a chart drawn alone and the check of the
  user sheet have `realm.new({})`: the same realm as any, of no directories.
- What looks something up takes the realm from what it already holds, never from a global
  "current" one: a validator from its ctx (`ctx.realm`), a run from its options
  (`opts.realm`), drawing from the node's document (`doc.realm`), commands from the
  dashboard (`d.realm`). A dashboard's callbacks hold its own run and document, so they
  never meet another dashboard's realm.
- The realm knows no driver, chart type or validator: each module finds its own with
  these two, as it does on Neovim's runtimepath, and keeps what it found per realm (a
  table with weak keys, the realm the key): `db.driver(scheme, realm)` (the directory of
  that name, else every driver for a scheme's alias), `registry.type(name, realm)`,
  `validators.list(realm)`.
- Only what may come from a config's directories is found this way. The plugin's own
  modules (`require("dbdash.util.error")`) are required as ever, and the config's Lua code
  and its directories' code write `require("x")` as ever: their `require` is the realm's.
- The directories are not added to Neovim's 'runtimepath': nothing in their `plugin/`,
  `ftplugin/` and the like ever runs.
- Highlight groups are Neovim's, one set for all: a chart type's are named after it
  (`DbDash<Type>...`); the first to define one wins.

Trust covers what a realm may load: each directory is recorded on its own (`trust.json`:
the relative path and hash of each `lua/**/*.lua`); a file added, removed or changed asks
again, and a file changed after it was trusted is refused when loaded.

## Data sources

Every data source is a driver (`db/drivers/<name>/`, see Extending): it has `connect` (a
database, queried) or `produce` (a source that sends data), its URL schemes, the options
it reads, its template dialect, and its checks (its validate.lua). A run finds it in its
dashboard's realm (`opts.realm`): a config's own driver, or one of Neovim's runtimepath. A
database's producer is the same for all of them (`db/driver.lua`).

```
db.run(url, query, opts, on_result, on_end) → handle { stop, report, stats, status }
  common: ${NAME} → db.driver(scheme, opts.realm) → db.validate (URL, options)
          → parse_url
          cancel token, on_stop cleanups, error wrapping, stats, back to the main loop;
          every item is checked as a result (db/lua_result.lua)
  produce(info, query, ctx)       exec, luastream, webhook: ctx.emit(rs),
                                  ctx.writer(delimiter, stream) cut into items (each a
                                  result of raw, stream: db/items.lua), ctx.set_status,
                                  ctx.on_stop; the run ends when it returns
  connect: db/driver.producer     sqlite, postgres, mysql, mssql, cassandra, mongodb, redis,
                                  http, lua; the loop:
    ctx.wait_tick(not_before, failures)   the next tick (opts.wait_tick: the panel's);
                                          earlier than not_before: it passes
    query()                               renders the query anew: sql, tag, options
    driver.execute: a Query, connect → execute → close (timeouts; cancelling stops it on
                    the server: stop waiting, cancel on the server, close)
    ctx.emit(rs, tag) / ctx.fail(err, tag), then wait for handle:report(ok) (the consumer)
    failures in a row: not_before = now + interval × min(2^(n-1), errors.backoff)
  on_result(err, value, vars, tag)  a result (one may hold many rows), or a query's error
```

`db.query` (the Lua API, `dbdash.query` in Lua code) is a run of one tick: its first
result; in a panel's Lua code it is given the panel's realm, from the Lua API a realm of
no directories.

`webhook://` is a producer like the others; the HTTP side is the network layer's:
`net/http_server` (connections, limits, Host and Origin checks, problem responses) and
`net/openapi` (`Api:handle`: the operation, its security and parameters, the body's
items by media type, validation, the response).

### Writing

```
dbdash.insert(table, rows)   dbdash.update(table, key, values, original)
dbdash.delete(table, key)    dbdash.exec(stmt, params)          on the panel's connection
  db/write.lua: an operation → the driver's statement → Connection:execute(stmt,
                { params })
    SQL drivers: the dialect's quote_ident for names, every value a bound parameter
                 (sqlite bind, postgres Parse/Bind/Execute, mysql COM_STMT_*, mssql
                 sp_executesql)
    cassandra: prepared statements (values encoded by the markers' types), writes as
               lightweight transactions (IF NOT EXISTS / IF <original>)
    mongodb insertOne / updateOne ($set) / deleteOne, values back to their types (types)
    redis: one script (EVAL) that checks the value read and writes; * the string keys,
           any other table a hash
  update, delete: WHERE the unique key (any columns that are one); update also the
                  original values
  insert, update, delete: no row written is a conflict, nothing is overwritten
  a commit's operations in one transaction (capabilities.transactions)
```

A driver says what it can: `capabilities.write`, `transactions`, `returning`. Without
transactions (cassandra, redis, a standalone mongodb) each operation stands alone. One that
cannot write (http, lua) errors, and its panel gives `write.handler`: Lua that takes the
changes and may call the same functions, in a trusted config as other Lua. Tables and
forms write through these functions only.

## State

A panel's state (`Panel.state`) is all there is to know about the panel at this moment,
in one table: who it is, what it is doing and its data. The panel is its only writer.
Every change (a query starts or ends, a result, an error, the dashboard hidden or shown,
its source's state) updates it and tells `panel:state(p, state, changed)` on `d.events`,
`changed` naming the fields that changed. Listeners read the state they are given, never
other fields of the panel.

```
Panel.state
  identity  path      the config file
            id        the panel's `id`, else "panel<N>"
            index     its place in the panels
            title     as shown: show.title, else "Panel N"
  status    fetching  it obtains data: a database is ticked (the dashboard is shown, or
                      show.refresh_hidden); a source that sends data is alive (starting,
                      running, listening)
            drawing   its results are committed and drawn: the dashboard is shown (always
                      with setup dashboard.pause_hidden = false)
            activity  "idle" | "querying" | "retrying"
            source    what a source that sends data says ("listening 127.0.0.1:8765",
                      "ended", "failed"); nil for a database
            next_at   its next tick (the countdown)
  data      result    the current result
            error     the current error
            prev      the result before it (meta.prev)
            run       the record of the run that made the data
            stream    a source that sends data: received, processed, dropped
```

A dashboard's state (`Dashboard.state`) sums its panels'; the dashboard is its only
writer. It follows its panels' `panel:state` and, when what it sums changes, tells
`dashboard:state(d, state, changed)` on `dashboard/events.lua`. A new result changes none
of it: what follows dashboards (the sidebar) is not told about every result.

```
Dashboard.state
  path      the config file
  title     the dashboard's title
  running   started (false: told once more when it stops)
  visible   a window of the current tab page shows it
  fetching  "all" | "some" | "none": its panels' state.fetching
  panels    { [id] = Panel.state }
```

```
the panel: its one writer
  Panel.state ─ panel:state(p, state, changed) ─┬─ the clock      changed.fetching: ticks or not
    (d.events)                                  ├─ history        changed.result / error
                                                ├─ track, thresholds   changed.result
                                                ├─ commit         into the document while drawing
                                                ├─ view/notifier  changed.error (errors.notify)
                                                └─ the dashboard  sums its panels
the dashboard: the sum
  Dashboard.state ─ dashboard:state(d, state, changed) ─┬─ sidebar   ● all fetching, ◐ some,
    (dashboard/events.lua)                              │            ○ none; ◌ not running
                                                        ├─ :DbDashStatus  d.state, each panel's
                                                        └─ :DbDashList    d.state
```

What a viewer changed without changing the data is the dashboard's view state: the groups
open (`d.open`) and each panel's `p.style` (the show its chart is built from: the tables'
sorting and collapsed groups, the series switched off, the node a tree is drilled into
and its nodes closed, the node a graph focuses, the lowest log level shown, the forms'
past values). `Dashboard:view_state` is what sessions keep of it (by group and panel id;
what is the moment's, a form's values being entered and its lookups' rows, is left out),
`Dashboard:restore_view` applies it (what the config has no more is skipped), with the
arguments (`session.state` / `restore`, `:DbDashMksession`, a version 2 file: `{ args,
view }` per dashboard); filters, pages and zoom are arguments already.

## Scheduling

`show.interval` is a panel's period: it shows new data at most once per period. One clock
per dashboard (`dashboard/timer.lua`) keeps every panel's next tick and the top-level
interval's (a tick for every panel) on one uv timer, and tells each tick as `panel:tick`.

```
wake: the deadlines that passed
  top-level due   → every panel (except one backing off: its retry time stays)
  a panel's own   → that panel
  both at once    → one tick (deadlines within 1% of the interval, at least 50 ms)
  each due panel: panel:tick, and its count restarts from now; a panel whose interval is
  the top-level one or longer only ever ticks with the others
panel:state       only panels whose state.fetching is true tick (changed.fetching:
                  hidden, shown again); one that starts fetching ticks now if it came due
dashboard:args    every count starts again (and every panel's run)
```

`panel:tick` listeners: the panel (a database's loop waiting in `ctx.wait_tick` queries; a
tick while the query runs is skipped, `panel:skipped`) and commit (a new period). A source
that sends data never waits for ticks.

A hidden dashboard (setup `dashboard.pause_hidden`) spends nothing on what is shown: each
panel sets its state (`dashboard:hidden` / `shown`): `drawing` false, and `fetching`
false for a database (unless `show.refresh_hidden`), so it gets no tick and is not
queried; nothing is committed and no frame is drawn. A source that sends data cannot be
paused without losing data: it keeps `fetching`, its items are still received and
processed (transform, history, thresholds and errors notify), and the latest is committed
when the dashboard is shown again.

User actions (`r`, changed arguments) restart the panel's run at once. Each run has a
number (`Panel.gen`): ticks and results of an older run are dropped.

Failures of a database back off in its loop (`db/driver.lua`): after the n-th in a row the
next query waits interval × 2^(n-1), at most interval × `errors.backoff`; the panel keeps
that time as its next deadline (countdown, `:DbDashStatus`); the first success returns to
the interval.

## Results

```
on_result → Panel:on_result: queued (setup push.max_queue, unlimited by default)
          → Panel:consume: one task, in order, one result at a time
              a query's result: query.transform (rendered with the query), rows check
              an item: query.transform rendered for it (or the item as it is)
          → Panel:settle: the run's record, then the state: its result or its error, its
              run and prev (`panel:state`, changed.result / changed.error);
              handle:report(ok) tells the source how it went
  panel:state listeners, in order:
              history (dashboard/history.lua), the values chart types keep (track.lua:
              the type's `track`), thresholds (thresholds.lua: the type's `levels`,
              `panel:threshold`), view/notifier (errors.notify), commit
              (commit.lua), the dashboard (its sum)
```

Between the sources and the charts there is one shape, a result set (`db/resultset.lua`:
`columns`, each `{ name, type, db_type? }`, and `rows`, NULL as `vim.NIL`); no source knows
a chart and no chart knows a source:

```
SQL, Redis, MongoDB, Cassandra   the driver's result set (its types) ───────────┐
http(s)://, webhook://, exec://  fixed columns, one row each (db/items.lua):    │
                                 status, headers, raw_headers, body, raw / a    │
                                 request's / raw, stream                        ├─► a result set
lua://, luastream:// emit        the code's result, checked (db/lua_result.lua) │
  ─► query.transform (Lua, optional): gets a copy (rs:index, rs:get), returns a │
     result, checked: each column a name and a logical type, each value as its  │
     type writes it (db/resultset.lua VALUES); anything else an error ──────────┘
  ─► Panel.state.result ─► commit ─► the chart's content (its type's parts) and its renderer:
     each reads its columns by their roles (the panel's `columns`: role x, y, series, value,
     ...; render/charts/lib/common.lua: C.role, C.role_opt, C.series); a missing one is
     a render error with the columns there are; C.num reads numbers, NULL and text that is
     none are left out; a table's and a text's, the panel's columns (columns.shown:
     show.columns, show.column_state)
```

A panel's `columns` (`columns/init.lua`) are what its result's columns are to it, one model
for tables, forms and charts: an ordered mapping from a column's name to its definition
(its roles in the chart, its label, how its values show, how it is edited and written, how
its view treats it). `columns.validate` checks them when the config loads against the chart
type's `roles` and `column_props` ([chart]); `columns.resolve(defs, rs)` joins them to a
result: the defined columns in order, then the result's others (the defaults: shown, not
editable, no role), each with its position, logical type and field type.

What a chart's fields are is checked when the config loads ([chart <type>]); whether its
columns are there and hold numbers only once a result comes (its render error).

A panel's templates (query.sql, query.transform, an item's transform, show.description)
are rendered by its run (`Run:render`), the one place their options are made (the
arguments, `meta`, the Lua globals, set_arg, and `require`: the realm's); the dashboard's
description by `Run.dashboard_opts` (the shared arguments, the dashboard's `meta`). So
`require("helpers")` in any of the config's Lua code finds its own directories' module
first, then Neovim's.

`dbdash.run(args)` in Lua code runs the panel's pipeline again with other arguments: a
query panel queries once, a push panel takes the current item again; nothing is settled.

A source that sends data does not back off: a failed item is that item only (its report
is ignored), and the next one replaces the error.

## Errors

Every error is a `dbdash.Error` (`util/error.lua`): a phase (config, template, connect,
tls, auth, query, transform, timeout, cancelled, ...), a message and, where they apply,
the driver, a code, more lines, the file and line. Raised with `errors.raise(phase,
message, extra)`; what is raised elsewhere (a string from Lua) becomes one with
`errors.wrap`. All read the same way: `[<driver> ]<phase> error: [<file>:<line>:
]<message>[ [code]]`. Internal signals (an HTTP rejection inside the server, a stopped
Lua guard) are tables of their own and never reach the user as such.

## Drawing

The model commits (`dashboard/commit.lua`), the one writer of what is shown: it writes it
into the document (built by `dashboard/document.lua` with the dashboard's realm,
`doc.realm`: its chart types' style and properties, [Styles](#styles)): each panel's title
(`show.title`, a template over its arguments rendered at each commit, `args.render`: no
Lua, so a draw never waits; without one, "Panel N" when the dashboard has more than one
panel, none when it has one; a group's title the same, in `dashboard/sections`), errors, argument lines, each chart's content (built here only, through
`render/content` with the type `doc.realm` finds; renderers read it with `content.root`),
and the status as element data (`Node:set_data`: running, a source's state, the next
tick). A panel's results are committed at most once per period: the first of a period at
once (a database's query of the tick), later ones at the next `panel:tick`; a tick with
nothing pending writes nothing; a hidden dashboard commits nothing, and what waited is
committed when it is shown. Only changes mark nodes dirty; a document that gets something
to update asks its view for a frame (`Document.on_update`). Whether a frame has something
to draw is the document's version against the last frame's (`Document:needs_frame`): a
style query (`css/style.get`, as getComputedStyle) may restyle early, the frame still
draws.

Every dashboard is drawn the same way: a header (the dashboard's title and ⓘ) and a grid
of panels, one panel being a grid of one. A panel's box holds, in order:

```
title line   title · ⓘ · its status slot     (when any of them can show; on a border:
                                             the top line)
error line   ✗ the error, wrapped, never cut
subtitle · argument line · the chart          (render.render draws the chart only)
```

```
view/dashboard.request_render  one frame for every request within 20 ms; none while hidden
  only element data changed: the status line, nothing else
  frame: css/style.restyle          cascade, styles shared by key, dirty subtrees only
         layout/view.reflow         the header and the grid: tracks, panel sizes, a
                                    layout cache
           layout/replaced.raster   a chart is a replaced element: render.render draws it
                                    (its type and renderer: the node's doc.realm)
         paint.view                 layers (paint/box: borders, padding) and each
                                    panel's status slot
         compositor.compose         layers into lines
         view/buffer.draw           changed lines and extmarks
         update_status              one mark per panel on its title line (and the
                                    header's countdown), placed by countdown_position:
                                    right_align / eol in the free cells after the title
                                    and ⓘ (cut with "…", left out without room),
                                    overlay at the line's start
```

A dashboard's panels may be grouped: a `section` (its `summary` line over its panels, as
HTML's `<details>`: closed, its panels neither query nor draw), repeated (`repeat: <arg>`:
a copy of the panel per value), hidden (`[hidden]`, from a template; `display: none`) or
another dashboard's (`embed`: its panels as a group). The grid is a tree of grid
containers: a section is an item of its parent's grid, a whole row by default (`section {
grid-column: "1 / -1" }`), and the container of its own items, with its parent's tracks
and gaps unless it sets its own (`inherit`, CSS's keyword); laid out, it is its summary
line's fragment then its items' (layout/view.lua: one layer each), and a closed one is
its summary only. Layers are matched to panels by their element (a panel out of view has
none). A table's header that scrolled off the window's top is shown in
its winbar (the table the cursor is in).

## Styles

css and dom are a browser's style engine and document, and like a browser's they come
with the standard: the base properties and the UA sheet. What they do not know is an
extension's: a chart type brings its own, and a document has those of its realm's chart
types (`dashboard/document.lua`: `registry.css(realm)`, a document of its own for a chart
drawn alone). css keeps nothing of a chart type globally.

| css and dom: the engine and the standard | a chart type (`render/charts/<type>/init.lua`): its own |
|---|---|
| nodes of any tag, events, dirty marks; selectors, specificity, the origins (UA, user, dashboard, panel), inheritance, computed styles (shared, dirty subtrees only), damage (repaint, relayout, rebuild), highlight groups made from computed styles | — |
| the base properties, as CSS's own: color and font, text, the box, display, content, grid layout; and those of every chart: renderer, canvas, palette | `properties`: its custom properties, registered in the documents of its realm (`doc.properties`): a type's own in its `init.lua` (pie: `--rose`, `--radial-scale`; bargauge: `--mode`, `--name-placement`, `--value-mode`; funnel: `--align`, `--min-size`, `--base-ratio`; sankey: `--node-align`; tree: `--edge`, `--fork`; candlestick: `--body`, `--cap`; contour: `--coloring`; splom: `--diagonal`, `--half`; ...), those several types read once in `render/charts/lib/properties.lua`, each type picking its own (`P.pick`; one definition, given by each): arcs (`--angle`, `--start-angle`, `--direction`, `--pad-angle`, `--min-angle`, `--hole`, `--ring`: pie, gauge, sunburst, chord), color scales (`--color-scale`, `--color-scheme`, `--color-reverse`, `--color-steps`: heatmap, calendar, bar, treemap, scatter, splom, parcats, contour), lines (`--curve`, `--dash`, `--fill`, `--lines`), legends (`--position`, `--display-mode`, `--sort`, `--sort-desc`), bars (`--gap`, `--background`, `--min-length`), flows and links (`--link-color`, `--arrow`), directions (`--orient`, `--orientation`); every one in `:help dbdash-css-custom` |
| the UA sheet (`css/ua.lua`), the defaults as a browser's html.css: the dashboard (header, panel, arguments, errors, countdowns), the sidebar, the parts charts share (plot, axis, legend, grid, mark, value, the threshold classes) | `style`: the default style of its own parts (a second UA sheet of the documents of its realm) |
| the base highlight groups (`css/hl.lua`): DbDashTitle, DbDashAxis, DbDashSeries1..8, DbDashSidebar*, ... | `highlights`: its own groups (stat: DbDashStatValue, DbDashStatUp, DbDashStatDown; candlestick: DbDashCandlestickUp, DbDashCandlestickDown; waterfall: DbDashWaterfallIncrease, DbDashWaterfallDecrease, DbDashWaterfallTotal), default=true so `:hi` wins; Neovim's groups are global, so a type's are named DbDash<Type>... |
| — | `parts`: its groups of elements |

Custom properties are as in CSS. A name starting with `--` is one: any sheet may set it and
read it as another property's whole value with `var(--name)` or `var(--name, fallback)`
(resolved with the computed style, `css/style.lua`). Unregistered, it inherits and its
value is kept as written. Its owner may register it (CSS's `@property`;
`css/properties.lua`'s `define`, a document's `doc.properties`): `parse` (its syntax:
`properties.syntax` has the usual ones), `inherited`, `initial`, `damage` (what a change
of it damages). Two types of a realm may register the same name only with the same
definition. A name css does not know and without `--` is an error.

A sheet parses with css's properties ([css]); the value of a registered property is
checked, with its line, against a realm's: [chart] for a config (the config's realm, the
user sheet too); setup (a realm of no directories), :DbDashStyle (the dashboard's) and a
chart drawn alone for their sheets. A value that does not parse at its computed style (a
`var()` to a wrong value) is unset, as in CSS: the parent's value for an inherited
property, else its initial one.

A chart type's parts are built by `render/content/chart.lua`: groups of items, each kept
while its signature stays (as a framework's keys). A type gives its own groups; the ones
charts share (series, legend, marks) are in `render/charts/lib/`.

So a chart type changes nothing in css or dom: its parts are elements of its own tags,
their look its style, its settings its properties, its colors its groups.

## User messages

Everything the plugin tells the user goes through `view/notifier` (`error`, `warn`,
`info`; "dbdash: " before each): command errors, setup errors, trust results, exports,
dashboard errors by `errors.notify`, thresholds that notify, failing event listeners
(through `util/emitter.on_error`). What a command prints as its output (`:DbDashList`) is
echoed.

## Events

Each dashboard tells on its own emitter, `d.events` (`util/emitter.lua`: listeners run at
once, in order); listeners of panel events get the panel first.

| Event | When | Listeners |
|---|---|---|
| `panel:tick` | the clock: a panel's deadline, the top-level one, catching up | the panel (its database's loop), commit |
| `panel:state` | the panel's state changed (`Panel.state`, sent whole; `changed`: which fields): a result, an error, querying, retrying, its source's state, fetching, drawing | the clock, history, track, thresholds, view/notifier, commit, the dashboard (its sum) |
| `panel:skipped` / `panel:cancelled` | a tick while the query ran / a run cancelled | history |
| `panel:threshold` | a value rose to a step that notifies | view/notifier |
| `table:staged` | how many changes a table stages changed (n) | view/edits (holds the panel while n > 0, autocommit false) |
| `panel:hold` / `panel:release` | a holder (its name) holds the panel's refreshes / lets go | the panel (its state: fetching, held; the refresh it missed when the last goes) |
| `panel:refresh_blocked` | the user asked a held panel to refresh (`r`, an argument) | the holders (view/edits: discard the staged changes?) |
| `dashboard:args` | the arguments changed | the clock, every panel (restart), commit |
| `dashboard:hidden` / `shown` | no window shows it / shown again | every panel (its state: fetching, drawing; commit follows its `panel:state`: what waited) |

For whoever follows every dashboard, `dashboard/events.lua`:

| Event | When | Listeners |
|---|---|---|
| `dashboard:started` / `stopped` | created / stopped | notifier (it listens to its `d.events`); the view closes its buffer |
| `dashboard:state` | what a dashboard sums changed (`Dashboard.state`: running, visible, fetching) | sidebar |
| `dashboard:error` | a config could not start | view/notifier |

The view listens to no data event: what it shows comes from the document. Events that
carry state send it whole (`panel:state`, `dashboard:state`); `panel:tick`,
`panel:skipped`, `panel:cancelled` and `panel:threshold` tell that something happened.

### Input

Keys are events. A key sheet maps selectors to keys and actions, cascaded as style sheets
are: a chart type's (`keys` in its init.lua), then setup's, the dashboard's, a panel's:

```
keys:
  "table cell":   { i: edit, dd: delete_row, f: filter_by_value }
  "chart.bar bar": { "<CR>": { set: { region: "{{ node.category }}" } } }
  "*":            { r: refresh, K: describe, gh: tooltip }
```

`view/buffer.lua` maps every key the sheets have once in the dashboard's buffer, after the
elements' `accesskey`s (each focuses its element; a button's presses it, as HTML's
activates it: `events.fire`, the `press` action at it). A key hit-tests the node at the
cursor (`events.hit_test`: the innermost element region painting recorded: a cell, a bar,
a legend item, a form field; renderers give theirs as `hits`, rows and columns) and finds
the rule (`css/keys.lua`, which parses the sheets too: the config's validators and setup
check them below events): from the target up, the first node a rule of that key matches
(`css/match.lua`; the most specific, then the latest origin). An action `false` leaves the
key to Vim there; a key every sheet turns off is not mapped. A mouse key is a click: the
cursor goes where it is (`getmousepos`) and it is a key there, its quick repeats
(`<2-LeftMouse>` ...) mapped as the same key unless a sheet has them; a click outside the
buffer, or where no rule has it, is Vim's (a table's header marks are elements of their
own, `sort-mark` and `filter-mark`, so a click on ⇅ or ⌕ sorts or filters). Its action is dispatched as
an `action` event at the target (`events.dispatch`: capture listeners from the root down
to it, its own, then bubble listeners back up to the root): the listeners of the action
run it, and may stop it. An action is a name: a chart type's (`actions` in its init.lua:
table edit, delete_row, next_page; form submit; ...) or a global one (`css/keys.lua`
GLOBAL: refresh, describe, export, tooltip, focus_next, focus_prev, press: `<CR>` on any
`button`, edit: `i`, a note where no chart that edits takes it first, ...); or a table: `{
set = {...} }` sets arguments (a drilldown), `{ open = file, args = {...} }` opens a
dashboard, `{ url = ... }` opens a URL; their values are templates over the node
(`node.value`, `node.attrs`, `row`). The event carries the target, the action, the count,
the register and the panel. The document's own actions are listeners on its root. Actions
do what they do through `commands.lua`, which the `:DbDash*` commands call too: setting
arguments, opening a dashboard or a dialog, a panel's write (`Panel:write`, then the panel
queries again). In an `inert` element (a panel writing, submitting) a key does nothing.

A chart's data is not an element per item: a line's points, a pie's cells, a flame
graph's frames would be thousands. A region may carry a datum instead
(`dbdash.render.Datum`, as an ECharts event's params): what is drawn there (a point's
series, x and value; a slice's share; a node's path; a span's tags), its title the
tooltip. Its node is the element it belongs to (the series, the bar, the legend item, the
chart), so selectors and key sheets work as for any element; the event carries the
datum (`ev.detail.datum`), links have it (`datum`, `node.value` its value), `gh` shows
its title and `gy` copies its value. What a chart's keys change is either an argument
(a time axis' zoom: `show.zoom` names the arguments of its range, the chart defines them,
the query reads them, as a table's pages) or its panel's view state (`p.style`: the
series turned off, the node drilled into or focused, the tree nodes closed, the lowest
log level shown), which the chart's content and renderers read as show fields. The
shared parts are in `render/charts/lib/`: `zoom.lua` (time axes), `tree.lua` (drilling,
a tree's nodes: flame, treemap, sunburst, tree), `links.lua` (focus: graph, sankey,
chord), `common.cell_hits` (the regions of things drawn on a canvas's cells).

The node at the cursor is focused (`doc.focus`; `view/dashboard.on_cursor` on
`CursorMoved`): `:focus` matches it, `:focus-within` its ancestors. When the sheets use
them, the elements whose state changes are marked dirty (below the nearest ancestor the
old and the new focus share): a restyle. `tabindex` orders the elements `<Tab>` moves
between (`events.tab_order`: above 0 by the value, then 0 as the document has them, a
negative one left out; panels have 0, `panels[].tabindex`); `accesskey` binds a key that
puts the cursor on an element (a panel: `panels[].accesskey`; a field, a button).

A dialog (`view/dialog.lua`, as HTML's `<dialog>`) is a small document of its own, its
sheet and keys, drawn in a float: editing a cell, a form in a float, confirming a button
(what it runs: the SQL, or a `write.handler`'s code and the changes it gets), an element's
`title` (its tooltip: chart types fill it for their parts: a
point, a bar, a slice, a node). The query, argument and description floats are dialogs.

Elements that write: a table with `write` (cells changed, rows added and deleted are kept
as `cell.dirty`, `row.new`, `row.deleted` until a commit, which a dialog shows as SQL
first), the `form` chart type (fields, `output`s, buttons; `insert`, `update`, `delete`,
`exec`, or setting arguments) and the buttons of a panel's title line (`show.buttons`).
They write through [Writing](#writing).

A button is one thing wherever it is (`render/buttons.lua` parses and checks it): an `op`
(a write; insert, update, delete and reset need a form's fields), a link, or a global
`action`. A form's are its content's; a panel's title line's are elements the commit
writes (`panel > panel-buttons > button`), which layout puts after the title and ⓘ (in a
border's title too) with their hit regions, so the status goes after them. Pressing either
is the global `press` (`view/form.press`): a form's fields when the panel is a form's,
else none.

A table's pages and filters are arguments: `paging` and its columns' `filter` name them
(`args.page`, `args.status`), its keys set them and the panel queries again, its query's
template reads them; `paging.count`, a query of the same arguments, runs when the others
change (not on a page turn). What of a panel's columns depends on its arguments (a
`hidden` template, a filter set) is `Panel:column_state()`, given to its show
(`show.column_state`) at each commit.

A table's edits are the panel's (`dashboard/edits.lua`): rows known by their key (its
columns of `key: true`, which [chart] gives the panel's `write.key`), cells changed, rows
added and deleted; its show gets them (`show.edits`), so its content marks them like any
other class (`.dirty`, `.new`, `.deleted`: backgrounds of their own, by 'background').
Editing a table is a form's: a column is a form's field (`columns.item`: its field type,
its definition the field's), one logic with the form chart. `i` on a cell is
`view/field.edit_value` (an option picked, a checkbox toggled, else a dialog form,
`view/dialog_form.lua`: the buffer is the values, typed in Insert mode; a field is the lines
from its extmark to the next field's, so a value may have many; labels, placeholders,
`validate`'s messages and buttons are virtual text, and a change that loses a field's mark
is taken back); a value its field does not take (`form/values.invalid`) keeps it open.
`o` is a form in a dialog (`view/row_form.lua`): the form chart's content and renderer
draw its fields into the dialog's text, its keys change the field under the cursor the
same way (the dialog held meanwhile: `dialog.hold`, so the one it opens does not close it),
and invalid fields keep the row out. A column's `default` and `placeholder` are evaluated
when a form needs them (`Panel:evaluate_async`: a render run, templates with `fields` and
`row` as well), `form/values.initial` and `hint` choose what a field starts at and shows.
`dd` marks a row; each change is staged,
then written at once (`write.autocommit`, the default) or when `<C-s>` commits what is
staged (autocommit false: the table is `[staging]`, its keys `u` and `<C-s>` apply);
either way `write.confirm` asks first in the dialog a button's `confirm` uses
(`view/edits.lua` `confirm`: what the write runs, `preview`). A
staged row keeps what was read of it (its key, its changed cells' values): the operations
(`db/write.lua`) find it by them, so a change made elsewhere since is a conflict, not a lost
update. Writing is `Panel:write` (one transaction), and an error comes back to the rows it
came from.

While changes are staged the panel's refreshes are held, by events that each layer knows
only its own of: `dashboard/edits` tells how many are staged (`table:staged`); its listener
(`view/edits`) holds the panel or lets it go (`panel:hold`, `panel:release`: a holder's
name); the panel, which knows nothing of edits, stops fetching while held (`Panel:status`:
no ticks, as when hidden), keeps a refresh asked for meanwhile (`missed`, run when the last
hold goes) and tells the holders of one the user asked for (`r`, an argument:
`panel:refresh_blocked`), whose listener asks whether to discard them.

What only the view chooses (a sort by a header, the groups closed) is the panel's view state
(`p.style`, as `:DbDashStyle` sets it): the show its chart is built from, not its config.

```
 i / o ──► dialog form ─┐
 dd ────────────────────┴► dashboard/edits (staged, what was read) ──► show.edits ──► .dirty
      autocommit: at once ─┐               │                                     .new .deleted
      else <C-s> ──────────┴► Panel:write  └► table:staged n ──► view/edits
                                │                                  n>0 ► panel:hold ──► Panel
                                │ error: its row, its cells           0 ► panel:release   (held:
                                │ (.error)                                                 no ticks,
                                └► the panel queries again                                 missed)
 r, an argument while held ──► panel:refresh_blocked ──► view/edits: "Discard ...?"
```
A table groups its rows (`group_by`: a head row per value, its rows' reduce, open or
closed) and merges equal values down a column (`merge`, as a timeline merges equal
states). A region a renderer gives may carry a `sticky` header (a table's header line):
while the cursor is in it and its header is above the window's top, the window's winbar
shows it (`view/sticky.lua`, following the cursor and the scrolling of the dashboard's
window from when its buffer is made). A table with pages has its pager in its content
(`button.prev`, `button.next`, `[disabled]` where there is no page), drawn on its page line
with their regions, their `<CR>` the table's `prev_page` / `next_page`. The `record` renderer draws the same elements a row down
the panel: a column's name is its header's region, its value its cell's, so its keys are
the table's.

A form is a chart like the others: its content (`form > fieldset > field`, `output`,
`button`) is built from the result and the show. A field is a column (`columns.item`, as
a table's edits): `show.fields` only lays the columns out (`form/spec.lua`; without it a
field per column and a button). What one types is the panel's view
state (`show.values`, with `touched`, `errors`, `status`), so a refresh keeps it. Its
fields' states are attributes the content sets (`validity`, `required`, `checked`, ...),
which the selector matcher reads as HTML's pseudo-classes (`:invalid`, `:user-invalid`,
`:checked`, ...): no state lives in the style system. It may have no query (its type's
`query_optional`: the panel's result is empty, nothing runs); a query fills its fields
from its first row. Its buttons write through the panel's `write` (the table, the key, the
handler) as one operation of `Panel:write`; a link button gets `fields`. A content may
ask for queries of its own (`data.queries`: a form's options and suggestions, their
fields bound as parameters): after a frame `view/lookups.lua` runs those that changed and
gives their rows back as the view's `show.lookups`, so a field another depends on
re-queries its options (a cascade). A field's `default` and `placeholder` that are
templates are evaluated the same way (`view/lookups.sync_defaults`: once, again after a
reset; the view's `show.defaults`, `show.hints`).

```
 key ──► form action ──► view/form ──► p.style (values, touched) ──► commit ──► form content
                                                                        │ data.queries changed
 view/lookups ◄─────────────────────────────────────────────────────────┘
   └► db.query (params bound) ──► p.style.lookups ──► commit (the options)
 button ──► view/form ──► Panel:write (write.table, write.key) ──► status, errors by field
```

## How it compares to a browser

| Browser | dbdash |
|---|---|
| task queue | a panel's queue of results |
| `setInterval` + `fetch` | the clock + a database's pull loop |
| WebSocket `onmessage` | a push source's producer |
| JS event handler | the consumer (transform, settle) |
| JS variables | the model (history, prev, store, values) |
| `requestAnimationFrame` writing the DOM | commit (at most once per panel period) |
| update the rendering (only what is dirty) | the view's frame |
| hidden tab: no rendering, slower timers | hidden dashboard: no frames, no commits, only refresh_hidden ticks; push sources keep receiving |
| a page's realm (`customElements`: its own elements; the built-in ones in every page) | a dashboard's realm (its config's drivers, chart types, Lua modules; Neovim's runtimepath in every realm) |

## Extending

A chart type and a driver are each a directory that says all there is about it; the
modules that use them find them in a realm, nothing lists or registers them. Built-ins and
the user's are found the same way, by their path on the realm's: put the same directories
under `~/.config/nvim/lua/dbdash/...` (every dashboard has them), or in a directory of a
config's `runtimepath:` (that config only; `example/extend/` has one of each, with
`runtimepath: [.]`).

A chart type: `render/charts/<type>/`

```
render/charts/gauge/
  init.lua        the type: what it is made of (the fields below)
  arc.lua         a renderer (one file each; any number)
  common.lua      code its renderers share (any name but init, validate)
  validate.lua    its checks (optional)
```

| File | Needed | What it is |
|---|---|---|
| `init.lua` | yes | the type, a table of the fields below |
| `<renderer>.lua` | one at least | `render(rs, show, ctx)` → lines, highlights and where its elements are (`hits`: rows, columns, node; a key's target; `datum`: what of its data is there; `sticky`: a header kept in view) (`dbdash.render.Output`): the chart in its box, from the result set's columns of its roles (`C.role(rs, show, "x")`, `C.series(rs, show)`; [Results](#results)); reads its parts' computed styles (`ctx.css:part(tag, spec)`, `:get`, `:hl`) |
| `validate.lua` | no | `[chart <type>]`: the show of the panels of this type (after chart) |
| other files | no | its own code (shared by its renderers) |

`init.lua`'s fields:

| Field | Needed | What it is |
|---|---|---|
| `renderers` | yes | the names of its renderers (files next to it), the first the default; a style's `renderer` picks another |
| `canvas` | no | the default canvas of a canvas renderer (braille, block, ...) |
| `parts` | yes | `{ key, build }`: its content as DOM, the elements sheets style (`render/content/chart.lua`'s `parts(model, groups)`: a model of the result, its groups of items) |
| `style` | no | the default style of its parts (`selector → properties`): a second UA sheet of its realm's documents |
| `properties` | no | its custom properties (`--name → { parse, inherited, initial, damage }`), registered in its realm's documents |
| `highlights` | no | its own highlight groups (`name → attributes`, usually a link, named DbDash<Type>...), default=true so `:hi` wins |
| `levels` | no | `levels(rs, show)` → `{ [source] = { level, step, value, below, column } }`: what its thresholds reach in a result (`render/thresholds.lua`: `steps`, `level`), by source (stat: `value`; table: a column); dashboard/thresholds.lua notifies when one rises to a step with `notify` |
| `roles` | no | `name → { required, multi, of }`: the parts a column plays in its charts (a panel's `columns`, `role:`): one column's or several's (`multi`), needed (`required`: true, or `fn(show)`, e.g. a heat map's value without bins), of another column (`of`: an error bar's); a `show.<role>_column(s)` of one is a config error; none: its columns have no role |
| `role_sets` | no | alternatives of roles, one of which must be there whole (`{ { "path" }, { "id", "parent" } }`: a tree's) |
| `column_props` | no | `name → check`: the properties of its columns only it reads (a kind: string, number, boolean, list, ...; or a function returning what is wrong) |
| `keys` | no | its key sheet (`selector → { key → action }`): the UA origin of its realm's documents, with the dashboard's default keys |
| `actions` | no | `name → fn(ev)`: listeners of the `action` event on its charts' nodes (`ev.target`, `ev.detail`: name, action, lhs, count, register, panel; `ev.dashboard`: what an action may do) |
| `args` | no | `args(show)` → argument specs its charts define (a table's page and filters): the panel's own unless it or the config declares one of the name |
| `paging` | no | `paging(show)` → `{ page, size, count }`: the argument of its page, and a count query the panel runs with its query (`rs.paging`) |
| `query_optional` | no | its panels may have no query: their result is empty, nothing runs (a form) |
| `track` | no | `track(rs, show)` → `value, keep`: a value of each result its panel keeps (the last `keep`), given to its renderers as `ctx.history` (stat: its change and sparkline) |

Outside it, checked by tests: `example/dbdash.schema.yaml` (show.type, the type's fields),
`doc/dbdash.txt` (the type, its parts, properties and groups), `example/charts/<type>.yaml`,
its tests and goldens. What several types share is in `render/charts/lib/` (no init.lua: not
a type): helpers, groups of items (series, legend, marks), property definitions, bars
(`lib/bars.lua`, floating ones too), arcs (`lib/arc.lua`: pie circles, gauges), the time
axis (`lib/timeaxis.lua`: timeline, gantt, candlestick), states (`lib/states.lua`: rows by
thing and time, their states, a value written in its cell; timeline, status, treemap), trees
(`lib/tree.lua`: a path column or id and parent columns; flame, sunburst, treemap, tree,
traces), links (`lib/links.lua`: source and target columns; sankey, graph, chord), flows
(`lib/flows.lua`: nodes and the bands between them; sankey, parcats), numbers
(`lib/numbers.lua`: a value as text, through its mappings, `util/units.lua` or a format, and
what a missing one shows), reducers (`lib/reduce.lua`: a column's rows to one value; stat,
gauge, legends, table footers) and value mappings (`lib/mappings.lua`: values, ranges,
patterns to a text and a class). Time columns are read with `util/time.lua` (numbers, or
the result's standard date, time and datetime strings; without a zone they are in
`show.time_zone`, UTC by default; shown in the machine's zone).

A driver: `db/drivers/<name>/`

```
db/drivers/sqlite/
  init.lua        the driver: what it is and does (the fields below)
  validate.lua    its checks
  thread.lua      its own code (any name but init, validate): a worker thread, a protocol
```

| File | Needed | What it is |
|---|---|---|
| `init.lua` | yes | the driver (`dbdash.db.Driver`, `db/types.lua`), a table of the fields below |
| `validate.lua` | yes | `[db <name>]` (after db): the databases of its type in a config: the URL's form and database.options (`db/checks.lua`'s `validator(name)` does both), and rules of its own (`checks.databases`, `url`, `options` to write them) |
| other files | no | its own code (sqlite's worker thread); what is not its own it requires: sockets and TLS (`net/`), cryptography (`crypto/`), results (`db/resultset.lua`) |

`init.lua`'s fields:

| Field | Needed | What it is |
|---|---|---|
| `name` | yes | its name: `database.type`, the directory's name |
| `schemes` | no | the URL schemes it takes (default `{ name }`; aliases: `postgresql`, `sqlite3`) |
| `capabilities` | no | `{ tls, sql, query_language }`: what docs and checks say of it |
| `dialect` | no | how template values are written in its queries (`db/dialect.lua`'s `make(name, { quote_string, quote_ident, boolean_literal, null, ... })`); standard SQL without one |
| `options` | no | the database.options it reads (`name → type or check`); `[db <name>]` reports the others |
| `query_optional` | no | a config may leave query.sql out (exec, webhook) |
| `parse_url` | no | completes the parsed URL (`dbdash.db.ConnInfo`): defaults, its own parts |
| `connect` | one of | a database: `connect(info)` → a `Connection` (`execute(query, opts)` → a result set, the one shape charts read: [Results](#results); `close`, `server_version`); `db/driver.lua`'s producer queries it on every tick |
| `produce` | the two | a source that sends: `produce(info, query, ctx)` sends results through `ctx` (`StreamCtx`: `emit`, `writer`, `fail`, `wait_tick`) until it returns |
| `cancel` | no | `cancel(conn, info)`: stops the query running on the server (a database) |

Outside it, checked by tests: the schema (database.type: the schemes), `doc/dbdash.txt`
(the scheme), an example (`example/databases/`, `example/push/`), its tests; optionally
`lua/dbdash/<name>/health.lua` for `:checkhealth dbdash.<name>` (Neovim finds health checks
by that path).

`register` in setup() stays for renderers of a type, canvases, ticks and palettes.

## Interfaces

| Interface | Defined in | Implemented by |
|---|---|---|
| a realm (`get_runtime_file`, `require`, its path) | `util/realm.lua` | made by `dashboard.prepare` (and `realm.new({})`); used by db, render/registry, config/validators to find their own |
| a driver (`dbdash.db.Driver`), `Connection`, `StreamCtx` | `db/types.lua` (base: `db/driver.lua`) | `db/drivers/<name>/init.lua`, found in a realm |
| a validator (name, checks, after, validate(cfg, ctx)) | `config/types.lua` | every `validate.lua` in a realm: css, db, args, dashboard, render, layout, each driver, each chart type |
| a chart type (renderers, parts, style, properties, highlights) | `render/registry.lua` (it finds them in a realm) | `render/charts/<type>/init.lua`, found in a realm |
| chart renderers, canvases, ticks, palettes, frames (the axes where `placement` puts them, hidden, or several on the right: the spec's `right_axes`, a combo's y2, y3, ...; the legend as a list or a table of each series' calcs, at the right, bottom, top or left, sorted) | `render/types.lua` (checked by `render/registry.lua`) | `render/charts/<type>/*`, `render/{canvas,ticks,palette,frame}/*` |
| `dbdash.render.Output` (lines and highlights): the chart only, never its title | `render/types.lua` | every renderer |
| a registered property (parse, inherited, initial, damage) | `css/properties.lua` (`define`; a document's `doc.properties`) | each chart type's `properties` |
| a chart's content (DOM) | `render/content` (`build` by commit with the type's `parts`, `root` for renderers) | each chart type's `parts`; read by table and text renderers |
| `dbdash.Error` | `util/error.lua` | every error shown to the user |
| a run of `db.run` (`dbdash.db.RunHandle`) | `db/init.lua` | used by `dashboard/panel.lua` |

## Directory map

```
lua/dbdash/
  init.lua, commands.lua   setup, mappings, the Lua API; commands and key actions
  view/                    dashboard (frames, starting), buffer (its keys), sidebar,
                           dialogs, notifier, trust's View float, argument prompts; a
                           table's edits (edits), its new row's form (row_form), a field's
                           value changed (field: a form's, a cell's)
  dashboard/               the model: the running dashboards (init), Dashboard, Panel, Run,
                           clock (timer), document, commit, history, track, thresholds,
                           events
  config.lua, config/      reading configs (the structure, runtimepath); finding and running
                           the validators, their interface
  options.lua, session.lua setup's options; argument values and view state in sessions
  trust.lua, metadata.lua  trust records (configs, directories); meta for templates and Lua
  events/                  input: hit tests, dispatch (capture, bubble), keys to actions,
                           focus, the <Tab> order
  layout/, paint/          grid and panels; display lists and boxes (borders, padding)
  columns/                 a panel's columns: their checks, joined to a result (resolve),
                           roles
  render/, compositor/     chart types (charts/<type>/: the type, its checks, its
                           renderers), their content, the registry, the interfaces; layers
                           into lines
  css/, dom/               the style engine and the standard (base properties, the UA
                           sheet, base highlight groups, custom and registered
                           properties, as a document has them), key sheets (parsing,
                           a key's rule: css/keys); documents and nodes
  db/                      db.run, the drivers' interface and base (types, driver, how
                           dialects are made, the checks they share), writing (write),
                           drivers
                           (drivers/<name>/: the driver, its checks, its files), results
                           (resultset: the structure and each type's values; items: the
                           fixed columns of what is not a table; lua_result: the check of
                           what Lua returns), the Lua of queries (lua_env)
  template/                the Jinja2 engine and its SQL filters
  net/, crypto/, yaml/     sockets, TLS, HTTP, OpenAPI; cryptography; YAML
  util/                    errors, JSON, UTF-8, numbers, units, time, shell, URLs, events, the Lua
                           sandbox (guard and helpers: Lua of queries and of templates),
                           realms, ...
```
