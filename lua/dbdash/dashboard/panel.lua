-- A panel (ARCHITECTURE.md#state): a run of its source (db.run: a database queried on its
-- ticks, or a source that sends data), the consumer that takes the results one at a time
-- through query.transform and the rows check, and its state (Panel.state), of which it is
-- the only writer. What it tells (events on its dashboard):
--   panel:tick (the clock)       a waiting database query runs; one while it runs is skipped
--   panel:state                  its state changed, sent whole with what changed (a result,
--                                an error, querying, its source, fetching, drawing...)
--   panel:skipped / cancelled    a tick while the query ran / a run cancelled (history)
--   panel:refresh_blocked        the user asked it to refresh while it is held
-- What it listens to besides the clock and the arguments: panel:hold / panel:release, a
-- holder (its name) holding its refreshes (view/edits.lua: a table's staged changes).
local async = require("dbdash.util.async")
local db = require("dbdash.db")
local errors = require("dbdash.util.error")
local Run = require("dbdash.dashboard.run")
local format_error = errors.format

local M = {}

---@class dbdash.Feed a run of a panel's source and its queue of results
---@field queue table[] results waiting for the consumer
---@field received integer
---@field processed integer
---@field dropped integer
---@field state string "starting" | "running" | "listening ..." | "ended" | "failed"
---@field token dbdash.db.CancelToken stops the run
---@field handle table? db.run's handle
---@field sql string? the rendered query of a source that sends data
---@field busy boolean? the consumer is working
---@field stopped boolean?
---@field ended boolean? the source returned (or failed)
---@field end_error table?
---@field finished boolean?

---@class dbdash.PanelState all there is to know about a panel (ARCHITECTURE.md#state)
---@field path string the config file
---@field id string the panel's `id`, else its index
---@field index integer
---@field title string as shown: show.title, else "Panel N"
---@field fetching boolean it obtains data: a database is ticked (shown, or refresh_hidden), a
---  source that sends data is alive
---@field drawing boolean its results are committed and drawn (the dashboard is shown)
---@field held string? who holds its refreshes (Panel:held: "staged"), else none
---@field activity "idle"|"querying"|"retrying"
---@field writing boolean it writes changes (Panel:write): it takes no keys
---@field source string? what a source that sends data says ("listening ...", "ended")
---@field next_at integer? loop time (ms) of its next tick
---@field result dbdash.db.ResultSet? the current result
---@field error table? the current error
---@field run table? the record of the run that made the data (meta.prev)
---@field prev table? the record before it
---@field stream dbdash.Feed? a source that sends data: received, processed, dropped

---@class dbdash.Panel
---@field d dbdash.Dashboard
---@field index integer
---@field cfg dbdash.PanelConfig
---@field sends boolean its source sends data (a driver with produce); a database is queried
---  on every tick
---@field node dbdash.dom.Node the panel's element
---@field chart_node dbdash.dom.Node its chart element
---@field state dbdash.PanelState its state (Panel:set writes it; panel:state tells it)
---@field running boolean a query of a tick runs
---@field current dbdash.Run? the run of that query
---@field gen integer the run's number (results of an older run are dropped)
---@field feed dbdash.Feed? the current run
---@field stream dbdash.Feed? the same (read by :DbDashStatus)
---@field waits_ticks boolean? its source waits for ticks
---@field start_tick boolean? the first wait of the run returns at once
---@field waiter fun(go: boolean)? resumes the source waiting for a tick
---@field committed boolean? a result was committed in this period (dashboard/commit.lua)
---@field pending boolean? a result waits for the next tick to be committed
---@field ended boolean? its source ended
---@field next_at integer? loop time (ms) of the next tick (Panel:schedule)
---@field retry_at integer? backing off: the next query not before
---@field backoff_mult integer? the interval's multiple while backing off
---@field failures integer? failures in a row
---@field sql string? last rendered query
---@field transform_code string? last rendered query.transform
---@field history dbdash.HistoryEntry[] (dashboard/history.lua)
---@field style table overrides from :DbDashStyle
---@field edits dbdash.Edits? a table's staged edits (dashboard/edits.lua)
---@field staged_n integer? how many changes it stages (dashboard/edits.lua: table:staged)
---@field holds table<string, true>? who holds its refreshes (panel:hold, panel:release)
---@field missed boolean? a refresh asked for while held: it runs when the last hold goes
---@field out_of_view boolean? in a closed or hidden group, or hidden (dashboard/sections)
---@field disposed boolean? removed from its dashboard (Panel:dispose)
---@field listeners table<string, function> what it listens to on its dashboard's events
---@field deferred boolean? it waits to come into view to start
---@field lookup_keys table<string, string>? the lookups asked last (view/lookups.lua)
---@field lookup_result dbdash.db.ResultSet? the result they were asked for
---@field evaluating boolean? its form's defaults are being evaluated (view/form.lua)
---@field runtime_style table? :DbDashStyle rules of the panel
---@field store table `store` of its Lua code
---@field meta table? the metadata of the last run (meta)
---@field values number[]? the values of stat charts (dashboard/track.lua)
---@field levels table<string, integer>? threshold levels reached (dashboard/thresholds.lua)
---@field refresh_count integer? meta.refresh_count
---@field prev table? the record of the last run (meta.prev)
---@field prev_runs table[]?
---@field prev_ok table? the record of the last successful run (meta.prev_ok)
---@field prev_ok_runs table[]?
---@field layout_cache table? (layout/view.lua)
---@field measured table? (layout/view.lua)
local Panel = {}
Panel.__index = Panel
M.Panel = Panel

local function opts()
  return require("dbdash.options").current
end

local function now()
  vim.uv.update_time()
  return vim.uv.now()
end

---A panel of dashboard `d`: it takes its ticks (panel:tick) and restarts when the
---arguments change (dashboard:args).
---@param d dbdash.Dashboard
---@param cfg dbdash.PanelConfig
---@return dbdash.Panel
function M.new(d, index, cfg)
  local p = setmetatable({
    d = d,
    index = index,
    cfg = cfg,
    running = false,
    -- its source sends data (a driver with produce): it runs its query once, until it ends
    sends = db.driver(cfg.database.type, d.realm).produce ~= nil,
    next_at = now(),
    history = {},
    style = {},
    store = {}, -- `store` of the panel's Lua code, for as long as the dashboard runs
  }, Panel)
  p.state = {
    path = d.path,
    id = cfg.id,
    index = index,
    title = p:title(),
    fetching = false,
    drawing = not d.paused, -- (and in view: Panel:status)
    activity = "idle",
    writing = false,
    next_at = p.next_at,
  }
  local function status()
    p:set(p:status())
  end
  p.listeners = {
    ["panel:tick"] = function(q)
      if q == p then
        p:on_tick()
      end
    end,
    ["dashboard:args"] = function()
      if not p.disposed then -- (one made again by this change: dashboard/repeat.lua)
        p:restart(nil, "args")
      end
    end,
    -- someone holds its refreshes (a table's staged edits: view/edits.lua), or lets go
    ["panel:hold"] = function(q, holder)
      if q == p then
        p.holds = p.holds or {}
        p.holds[holder] = true
        p:set(p:status())
      end
    end,
    ["panel:release"] = function(q, holder)
      if q == p and p.holds and p.holds[holder] then
        p.holds[holder] = nil
        p.holds = next(p.holds) and p.holds or nil
        p:set(p:status())
        if not p.holds and p.missed then -- (a refresh asked for meanwhile: now)
          p.missed = nil
          p:start()
        end
      end
    end,
    -- hidden / shown: whether it fetches (a database) and draws
    ["dashboard:hidden"] = status,
    ["dashboard:shown"] = status,
  }
  for type, fn in pairs(p.listeners) do
    d.events:on(type, fn)
  end
  return p
end

---Removed from its dashboard (its panels made again): what runs stops, it listens no more.
function Panel:dispose()
  self.disposed = true
  self:cancel("removed")
  for type, fn in pairs(self.listeners or {}) do
    self.d.events:off(type, fn)
  end
end

---Tell something on the dashboard's events (the panel first).
function Panel:emit(event, ...)
  self.d.events:emit(event, self, ...)
end

-- The state ---------------------------------------------------------------------------

local NONE = vim.NIL -- a field set to nothing (Panel:set)

local function same(key, a, b)
  if key == "error" then
    return (a and format_error(a)) == (b and format_error(b))
  end
  return a == b
end

---Set fields of the panel's state (NONE: no value) and tell what changed, the state whole
---(panel:state). Nothing changed: nothing is told.
---@param fields table<string, any>
function Panel:set(fields)
  local st, changed = self.state, nil
  for k, v in pairs(fields) do
    if v == NONE then
      v = nil
    end
    if not same(k, st[k], v) then
      changed = changed or {}
      changed[k] = true
    end
    st[k] = v
  end
  if changed then
    self:emit("panel:state", st, changed)
  end
end

---Whether it fetches and draws now: a database is ticked while the dashboard is shown
---(or show.refresh_hidden) and nothing holds it (panel:hold), a source that sends data
---while it is alive (hiding or holding cannot pause it without losing data); results are
---drawn while the dashboard is shown. `held`: who holds it ("staged"), else none.
---@return table<string, any> fields: fetching, drawing, held (Panel:set takes more)
function Panel:status()
  local d, feed = self.d, self.feed
  local alive = feed ~= nil and not feed.stopped and not feed.finished
  local fetching = alive
  local shown = not d.paused and not self.out_of_view -- (a closed group's: dashboard/sections)
  local held = self:held()
  if not self.sends then
    fetching = alive and (shown or self.cfg.show.refresh_hidden == true) and not held
  end
  return { fetching = fetching, drawing = shown, held = held or NONE }
end

---Who holds its refreshes ("staged", ...; sorted, joined), or nil: a source that sends
---data is never held.
---@return string?
function Panel:held()
  if self.sends or not self.holds then
    return nil
  end
  local who = vim.tbl_keys(self.holds)
  table.sort(who)
  return table.concat(who, ", ")
end

---Its next tick at loop time `at` (the clock's deadline; the countdown).
---@param at integer?
function Panel:schedule(at)
  self.next_at = at
  self:set({ next_at = at or NONE })
end

---Seconds until the panel's next refresh.
function Panel:remaining()
  if not self.next_at then
    return 0
  end
  return math.max(0, math.ceil((self.next_at - now()) / 1000))
end

---show.title as the arguments make it (a template over the panel's arguments; one that
---fails is shown as written); nil without one.
---@return string?
function Panel:rendered_title()
  local t = self.cfg.show.title
  if not t or t == "" then
    return nil
  end
  local A = require("dbdash.args")
  return A.render(t, self.cfg.visible_args or {}, A.resolve_panel(self.cfg, self.d.arg_state)) or t
end

---Title used in headers, status and pickers.
function Panel:title()
  return self:rendered_title() or ("Panel %d"):format(self.index)
end

---The title shown on the panel's title line: show.title, else "Panel N" among several
---panels; nil for the only panel without a title (nothing to tell it apart from).
---@return string?
function Panel:shown_title()
  return self:rendered_title() or (#self.d.panels > 1 and self:title() or nil)
end

---The effective show config (config file + :DbDashStyle overrides).
function Panel:show_config()
  local cs = self:column_state()
  if next(self.style) == nil and not self.edits and not cs then
    return self.cfg.show
  end
  local show = vim.deepcopy(self.cfg.show)
  for k, v in pairs(self.style) do
    show[k] = v
  end
  show.edits = self.edits -- what is staged (dashboard/edits.lua)
  show.column_state = cs
  return show
end

---What of its columns depends on the arguments (show.column_state): those a `hidden`
---template hides, those filtered (their filter's argument not empty); nil when none do.
---@return { hidden: table<string, boolean>, filtered: table<string, boolean> }?
function Panel:column_state()
  local args = require("dbdash.args")
  local hidden, filtered, values = {}, {}, nil
  local any = false
  for _, c in ipairs(self.cfg.columns or {}) do
    local tpl = c.hidden
    if type(tpl) == "string" then
      values = values or args.resolve_panel(self.cfg, self.d.arg_state)
      local out = args.render(tpl, self.cfg.visible_args, values) -- (fails: shown)
      hidden[c.name] = out ~= nil and require("dbdash.dashboard.sections").truthy(out)
      any = true
    end
    if c.filter then
      local spec = self:arg_spec(c.filter)
      local v = spec and args.value(spec, self.d.arg_state)
      filtered[c.name] = v ~= nil and v ~= vim.NIL and v ~= ""
      any = true
    end
  end
  return any and { hidden = hidden, filtered = filtered } or nil
end

---A visible argument of the panel by name (a local one shadows a shared one).
function Panel:arg_spec(name)
  for _, spec in ipairs(self.cfg.visible_args) do
    if spec.name == name then
      return spec
    end
  end
end

---A run of the panel's pipeline (dashboard/run.lua).
---@param kind "refresh"|"callback"|"push"|"render"|"write"?
---@return dbdash.Run
function Panel:new_run(values, parent, kind)
  return Run.new(self, values, parent, kind)
end

-- The run -----------------------------------------------------------------------------

---The options of the panel's queries: the same for every query of a run, and those of one
---run (its arguments, meta and Lua globals).
---@param run dbdash.Run?
function Panel:query_opts(run)
  local q = self.cfg.query
  local o = {
    max_rows = q.max_rows,
    timeout = q.timeout,
    options = self.cfg.database.options,
    base_dir = self.d.cfg.dir,
    realm = self.d.realm, -- where its driver is found
    password_cmd = self.cfg.database.password_cmd,
    source = vim.fn.fnamemodify(self.d.path, ":~:."),
    line = q.sql_line,
    -- curl -c writes a cookie file: allowed when the config was trusted for it
    allow_writes = self.d.writes_trusted == true,
    -- failures in a row back off (db/driver.lua); a restarted run goes on counting
    interval = self.cfg.show.interval,
    backoff = opts().errors.backoff,
    failures = self.failures,
  }
  if run then
    o.args, o.meta, o.lua = run.args, run.meta, run.lua
    o.cancel = run.life.cancel -- cancelling the run stops the query
  end
  return o
end

---The chart's pages (its type's `paging`: a table's show.paging); nil without.
---@return dbdash.render.Paging?
function Panel:paging()
  local t = require("dbdash.render.registry").type(self.cfg.show.type, self.d.realm)
  return t and t.paging and t.paging(self.cfg.show) or nil
end

---What the count of pages depends on: the arguments but the page.
local function count_key(values, page)
  local names = vim.tbl_keys(values)
  table.sort(names)
  local parts = {}
  for _, n in ipairs(names) do
    if n ~= page then
      local ok, v = pcall(vim.json.encode, values[n])
      parts[#parts + 1] = n .. "=" .. (ok and v or tostring(values[n]))
    end
  end
  return table.concat(parts, "\0")
end

---The count query of the run (show.paging.count), on the query's connection after it,
---when it has not run for these arguments (a page turn keeps the count; a refresh, r,
---forgets it: Dashboard:restart).
function Panel:count_for(run)
  local pg = self:paging()
  if not (pg and pg.count) then
    return nil
  end
  local key = count_key(run.values, pg.page)
  if key == self.count_key then
    return nil
  end
  run.count_key = key
  run.also = { stmts = { run:render(pg.count, 1) }, results = {} }
  return run.also
end

---rs.paging: the page shown, rows per page, the rows of all pages (the count, kept for the
---arguments it ran for) or why there is none.
function Panel:page_of(run, rs)
  local pg = self:paging()
  if not pg then
    return
  end
  local r = run.also and run.also.results[1]
  if r then
    self.count_key = run.count_key
    if r.error then
      self.page_count, self.count_error = nil, r.error.message
    else
      local v = r.rows and r.rows[1] and r.rows[1][1]
      self.page_count, self.count_error = tonumber(v), nil
    end
  end
  local size = type(pg.size) == "string" and tonumber(run.values[pg.size]) or pg.size
  rs.paging = {
    page = tonumber(run.values[pg.page]) or 1,
    size = size,
    count = pg.count and self.page_count or nil,
    count_error = pg.count and self.count_error or nil,
  }
end

---A new run of the panel, rendered for one query (on a tick): its sql, the run (passed
---along with the result) and the options of its query. Inside the source's task; raises
---template errors (the run is self.current).
function Panel:prepare_run()
  local run = self:new_run()
  self.current = run
  self.running = true
  self.refresh_count = (self.refresh_count or 0) + 1 -- meta.refresh_count
  self:set({ activity = "querying" })
  local sql, code = run:render_templates()
  run.record.sql, run.code = sql, code
  if run.depth == 0 then
    self.sql, self.transform_code = sql, code
  end
  return sql, run, { args = run.args, meta = run.meta, lua = run.lua, also = self:count_for(run) }
end

---Wait in the source's task for the panel's next tick; false when the run stopped. The
---first wait of a run returns at once. `not_before`: the source backs off after `failures`
---failures in a row (db/driver.lua): its next query not before then (the clock's deadline
---for the panel, its countdown and :DbDashStatus show it).
function Panel:wait_tick(gen, not_before, failures)
  if gen ~= self.gen then
    return false
  end
  self:back_off(not_before, failures)
  self.waits_ticks = true
  if self.start_tick then
    self.start_tick = false
    return true
  end
  local go = async.await(function(cb)
    self.waiter = cb
  end)
  return go == true and gen == self.gen
end

---Back off until `not_before` (nil: back to the interval).
function Panel:back_off(not_before, failures)
  self.failures = failures
  local clock = self.d.clock
  if not_before and not self.state.fetching then
    return -- hidden: no ticks to wait for
  end
  local was = self.retry_at ~= nil
  local interval = self.cfg.show.interval
  self.retry_at = not_before
  self.backoff_mult = not_before and math.floor((not_before - now()) / interval + 0.5) or nil
  if not_before then
    self:schedule(not_before)
  elseif was and clock then
    clock:reset(self)
  end
  if clock and (not_before or was) then
    clock:arm()
  end
  self:set({ activity = not_before and "retrying" or "idle" })
end

---A tick (panel:tick from the clock): a source waiting for it queries now; one that is
---still querying skips it (and it is recorded).
function Panel:on_tick()
  local w = self.waiter
  if w and not self.running then
    self.waiter = nil
    w(true)
  elseif self.waits_ticks and not self.ended then
    self:emit("panel:skipped")
  end
end

---(Re)start the panel's source: a new run (the old one, if any, stops first). Out of view
---(a closed or hidden group's, hidden itself: dashboard/sections.lua) it waits until it
---comes into view.
function Panel:start()
  if self:held() then -- (its result stays: it runs when the last hold goes)
    self.missed = true
    return
  end
  self:stop_run("restarted")
  if self.out_of_view and not self.cfg.show.refresh_hidden then
    self.deferred = true
    return
  end
  self.deferred = nil
  if self.cfg.query.none then -- no query (a form's): its result is empty, nothing runs
    local run = self:new_run(nil, nil, "refresh")
    self:settle(run, nil, require("dbdash.db.resultset").new({}, {}))
    return
  end
  local gen = self.gen
  local feed = {
    queue = {},
    received = 0,
    processed = 0,
    dropped = 0,
    state = "starting",
    token = require("dbdash.db.cancel").new(),
  }
  self.feed = feed
  self.stream = feed -- :DbDashStatus reads the counts as `stream`
  self.waits_ticks, self.start_tick, self.waiter = false, true, nil
  self.committed, self.pending = false, false -- a new period
  if self.sends then
    self.ended = nil
  end
  local o = self:query_opts()
  o.cancel = feed.token
  o.on_status = function(text)
    if self.gen == gen then
      feed.state = text
      self:set({ source = text })
    end
  end
  local query
  if self.sends then
    query = function()
      -- rendered once per start (the arguments and meta of that moment)
      local run = self:new_run(nil, nil, "render")
      feed.sql = run:render_sql(feed.token)
      o.args, o.meta, o.lua = run.args, run.meta, run.lua
      if feed.state == "starting" then
        feed.state = "running"
      end
      return feed.sql
    end
  else
    feed.state = "running"
    query = function()
      return self:prepare_run()
    end
    o.wait_tick = function(not_before, failures)
      return self:wait_tick(gen, not_before, failures)
    end
  end
  -- its state first: it fetches (the source may query at once)
  local fields = self:status()
  fields.stream = feed
  if self.sends then
    fields.source, fields.error = feed.state, NONE
  end
  self:set(fields)
  feed.handle = db.run(self.cfg.database.url, query, o, function(err, v, run)
    self:on_result(gen, err, v, run)
  end, function(err)
    self:on_end(gen, err)
  end)
end

---Restart: the user asked (r, changed arguments), or a write. A query running is
---cancelled (`reason`: why). Held (panel:hold), it runs when the last hold goes; one the
---user asked for (`asked`: "refresh" r, "args" changed arguments) is panel:refresh_blocked
---to the holders.
---@param reason string?
---@param asked "refresh"|"args"|nil
function Panel:restart(reason, asked)
  local held = self:held()
  if held then
    self.missed = true
    if asked then
      self:emit("panel:refresh_blocked", asked, held)
    end
    return
  end
  self:cancel(reason or "replaced by a new refresh")
  self:start()
end

---Stop the run: results still queued are dropped, and late ones.
---@param reason string?
function Panel:stop_run(reason)
  local feed = self.feed
  self.gen = (self.gen or 0) + 1
  local w = self.waiter
  if w then
    self.waiter = nil
    w(false)
  end
  if feed and not feed.stopped then
    feed.stopped = true
    feed.queue = {}
    feed.token:cancel(reason or "stopped")
  end
end

---Cancel what runs (dashboard stopped, restarted): the run stops, a query running is
---closed as cancelled with the reason (meta.prev); the panel shows no error.
---@param reason string
function Panel:cancel(reason)
  self:stop_run(reason)
  local run = self.current
  if run then
    self.current = nil
    self.running = false
    run.life.cancel:cancel(reason)
    run:finish(errors.new({ phase = "cancelled", message = "query cancelled: " .. reason }))
    self.prev, self.prev_runs = run.record, run.life.runs
    self:emit("panel:cancelled", reason)
    run.life.cancel:release()
  end
  local fields = self:status()
  fields.activity = "idle"
  self:set(fields)
end

-- The consumer --------------------------------------------------------------------------

---A result of the run (on the main loop): queued, then taken by the consumer.
function Panel:on_result(gen, err, value, run)
  local feed = self.feed
  if gen ~= self.gen or not feed or feed.stopped then
    return
  end
  feed.received = feed.received + 1
  local max = opts().push.max_queue
  if max and #feed.queue >= max then
    table.remove(feed.queue, 1)
    feed.dropped = feed.dropped + 1
  end
  feed.queue[#feed.queue + 1] = { err = err, value = value, run = run }
  self:consume(gen, feed)
end

---The consumer: one task taking the queued results in order, one at a time, through
---query.transform and the rows check to settle().
---@param feed dbdash.Feed
function Panel:consume(gen, feed)
  if feed.busy then
    return
  end
  feed.busy = true
  async.run(function()
    while self.gen == gen and not feed.stopped and #feed.queue > 0 do
      local item = table.remove(feed.queue, 1)
      local run = item.run or (item.err and self.current) or nil
      if not run then -- an item of a source that sends data
        run = self:new_run(nil, nil, "push")
        run.item = { value = item.value }
        self.refresh_count = (self.refresh_count or 0) + 1 -- meta.refresh_count
      end
      local err, rs = item.err, nil
      if not err then
        local ok, res = pcall(self.apply_transform, self, run, item.value)
        if ok then
          rs = res
        else
          err = res
        end
      end
      self:settle(run, err and errors.wrap(err) or nil, rs)
    end
  end, function(err)
    feed.busy = false
    if err then
      self:set({ error = errors.wrap(err) }) -- the consumer itself failed
    end
    if self.gen == gen and feed.ended then
      self:finish_feed(feed)
    end
  end)
end

---The run of a callback (dbdash.run()) at once: a database is queried with the callback's
---arguments; an item of a source that sends data is taken again. Inside a task.
---@param run dbdash.Run
---@return dbdash.db.ResultSet
function Panel:pipeline(run)
  if run.item then
    return self:apply_transform(run, run.item.value)
  end
  local sql, code = run:render_templates()
  run.record.sql, run.code = sql, code
  local rs = db.query_async(self.cfg.database.url, sql, self:query_opts(run))
  return self:apply_transform(run, rs)
end

---query.transform on a result (a query's, or an item's of a source that sends data), and
---the check of what it returns. Inside a task.
---@param run dbdash.Run
---@param rs dbdash.db.ResultSet
function Panel:apply_transform(run, rs)
  local q = self.cfg.query
  local lua_result = require("dbdash.db.lua_result")
  local started = vim.uv.hrtime()
  if run.item then
    run.record.sql = self.feed and self.feed.sql
    run.code = run:render_transform()
  end
  -- the query's own result (before query.transform)
  run.record.query = lua_result.to_lua(rs)
  if run.code then
    local out = M.transform(run.code, rs, {
      source = vim.fn.fnamemodify(self.d.path, ":~:."),
      line = q.transform_line,
      args = run.args,
      meta = run.meta,
      lua = run.lua,
      timeout = q.timeout or require("dbdash.options").default_ms("timeout"),
      max_rows = q.max_rows or opts().defaults.max_rows,
      cancel = run.life.cancel,
    })
    out.elapsed_ms = rs.elapsed_ms
    rs = out
  end
  if run.item then
    rs.elapsed_ms = (vim.uv.hrtime() - started) / 1e6
  end
  run.record.result = lua_result.to_lua(rs)
  return rs
end

---Run query.transform on a result set (given to the script as `rs`: db/lua_result.lua
---to_lua) and check what it returns. Inside a util.async task.
---@return dbdash.db.ResultSet
function M.transform(code, rs, o)
  local lua_result = require("dbdash.db.lua_result")
  local vars = { rs = lua_result.to_lua(rs) }
  local value = require("dbdash.db.lua_env").run(code, {
    phase = "transform",
    source = o.source,
    line = o.line,
    args = o.args,
    meta = o.meta,
    lua = o.lua,
    vars = vars,
    timeout = o.timeout,
    cancel = o.cancel,
  })
  return lua_result.normalize(value, { max_rows = o.max_rows, phase = "transform" })
end

---The end of one result: its record, then the state: the result or the error, the run
---and the one before (one panel:state); the source is told how it went (a database backs
---off after failures).
function Panel:settle(run, err, rs)
  local ticked = run.record.kind == "refresh"
  local fields = {}
  if ticked and self.current == run then
    self.running = false
    self.current = nil
    fields.activity = self.retry_at and "retrying" or "idle"
  end
  local feed = self.feed
  if feed then
    feed.processed = feed.processed + 1
  end
  run:finish(err)
  self.prev, self.prev_runs = run.record, run.life.runs
  run.life.cancel:release()
  if err then
    fields.error = err
  else
    self.prev_ok, self.prev_ok_runs = run.record, run.life.runs
    if ticked then
      self:page_of(run, rs)
    end
    -- how long the data took: a query's own time, or the item's processing
    run.record.data_ms = ticked and rs.elapsed_ms or run.record.elapsed_ms
    fields.result, fields.error = rs, NONE
  end
  fields.prev = self.state.run or NONE
  fields.run = run.record
  self:set(fields)
  if feed and feed.handle and run.depth == 0 then
    feed.handle:report(err == nil) -- the source counts failures in a row
  end
end

---The run ended (a source that sends data returned or failed): finish once the queue is
---drained.
function Panel:on_end(gen, err)
  local feed = self.feed
  if gen ~= self.gen or not feed then
    return
  end
  if err and err.phase == "cancelled" and feed.stopped then
    return -- stopped on purpose
  end
  feed.ended = true
  feed.end_error = err
  if not feed.busy then
    self:finish_feed(feed)
  end
end

---The panel stops: the state "ended" or "failed", its last result committed now.
function Panel:finish_feed(feed)
  if feed.finished then
    return
  end
  feed.finished = true
  feed.state = feed.end_error and "failed" or "ended"
  self.ended = true
  self.running = false
  self.next_at = nil
  local fields = self:status()
  fields.source, fields.activity, fields.next_at = feed.state, "idle", NONE
  if feed.end_error then
    fields.error = feed.end_error
  end
  self:set(fields)
end

-- Templates outside a run ---------------------------------------------------------------

---The panel's show.description rendered with its arguments and metadata (Markdown).
function Panel:describe_async(cb)
  local show = self.cfg.show
  Run.describe_async(function()
    local run = self:new_run(nil, nil, "render")
    run.read_only = true -- showing a description does not change arguments
    return run:render(show.description, show.description_line)
  end, cb)
end

---Evaluate the fields' `default` and `placeholder` (a string is a template: rendered now,
---each time one is needed, with the panel's arguments, meta and Lua; `fields` the values of
---the fields before it, a new row's defaults so far; `row` the row edited, by column) for a
---form or a table's edit; `cb({ defaults, hints, errors })` by field name (a default
---parsed by its field's type; a template that fails: its error, the field empty).
---@param items dbdash.form.Item[]
---@param values table<string, any> the values there are (a row edited; {} for a new one)
---@param cb fun(r: { defaults: table, hints: table, errors: table<string, string> })
function Panel:evaluate_async(items, values, cb)
  local V = require("dbdash.render.charts.form.values")
  local tf = require("dbdash.render.charts.form.content").template_fields
  local nn = require("dbdash.util.null").nn
  local out = { defaults = {}, hints = {}, errors = {} }
  Run.describe_async(function()
    local run = self:new_run(nil, nil, "render")
    run.read_only = true
    local fields = vim.deepcopy(values)
    local row = next(values) and tf(values) or nil
    for _, it in ipairs(items) do
      for _, key in ipairs({ "default", "placeholder" }) do
        local v = nn(it.raw[key])
        local into = key == "default" and out.defaults or out.hints
        if type(v) == "string" then
          local ok, text =
            pcall(run.render, run, v, 1, { vars = { fields = tf(fields), row = row } })
          if ok then
            text = vim.trim(text)
            into[it.name] = key == "default" and V.parse(it, text) or text
          else
            out.errors[it.name] = key
              .. ": "
              .. (type(text) == "table" and text.message or tostring(text))
          end
        elseif v ~= nil then
          into[it.name] = v
        end
      end
      if V.empty(fields[it.name]) and out.defaults[it.name] ~= nil then
        fields[it.name] = out.defaults[it.name]
      end
    end
    return out
  end, function(err)
    if err then
      out.errors[""] = type(err) == "table" and err.message or tostring(err)
    end
    cb(out)
  end)
end

-- Writing ---------------------------------------------------------------------------------

---The options of the panel's writes: those of its queries (its database, the run's Lua
---globals), without what only a run of its source has.
---@param run dbdash.Run?
function Panel:write_opts(run)
  local o = self:query_opts(run)
  o.interval, o.backoff, o.failures = nil, nil, nil
  return o
end

---Write operations through the panel's database (db/write.lua), in one transaction. Inside
---a task; raises.
---@param ops dbdash.db.WriteOp[]
---@param run dbdash.Run?
---@return dbdash.db.WriteResult[]
function Panel:commit_async(ops, run)
  return require("dbdash.db.write").commit_async(self.cfg.database.url, ops, self:write_opts(run))
end

---Write changes through the panel (ARCHITECTURE.md#data-sources): write.handler when it has one
---(Lua given `changes`, with dbdash.insert/update/delete/exec/write), else db.write on its
---database in one transaction; then a database panel queries again. The panel is inert
---while it writes (state.writing). `cb(err, results)` on the main loop.
---@param ops dbdash.db.WriteOp[]
---@param cb fun(err: dbdash.Error?, results: any)
function Panel:write(ops, cb)
  local run = self:new_run(nil, nil, "write")
  self:set({ writing = true })
  local wr = self.cfg.write
  async.run(function()
    if wr and wr.handler then
      return require("dbdash.db.lua_env").run(wr.handler, {
        phase = "write",
        source = vim.fn.fnamemodify(self.d.path, ":~:."),
        line = wr.handler_line,
        args = run.args,
        meta = run.meta,
        lua = run.lua,
        vars = { changes = vim.deepcopy(ops) },
        timeout = self.cfg.query.timeout or require("dbdash.options").default_ms("timeout"),
        cancel = run.life.cancel,
      })
    end
    return self:commit_async(ops, run)
  end, function(err, results)
    vim.schedule(function()
      err = err and errors.wrap(err) or nil
      run:finish(err)
      run.life.cancel:release()
      self:set({ writing = false })
      if not self.sends then
        self:restart("written")
      end
      cb(err, results)
    end)
  end)
end

---Render the templates in a task; `cb(err, sql, transform_code)` on the main loop.
function Panel:render_async(cb)
  async.run(function()
    return self:new_run(nil, nil, "render"):render_templates()
  end, function(err, sql, code)
    vim.schedule(function()
      if not err then
        self.sql, self.transform_code = sql, code
      end
      cb(err, sql, code)
    end)
  end)
end

return M
