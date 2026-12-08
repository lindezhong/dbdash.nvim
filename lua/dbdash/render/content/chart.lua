-- The content of the plotted chart types as DOM, like an SVG chart's elements (one per
-- item of the data; the pixels, lines and ticks are the raster's, like path data). A chart
-- type (render/charts/<type>/init.lua) gives its model (the items in the order its
-- renderers draw them) and its groups of items (render/charts/lib/groups.lua: those
-- charts share); this builds their elements, keeping a group's while its items'
-- signatures stay (as a framework's keys). The elements are kept in chart.content_items
-- for the renderers.
local content = require("dbdash.render.content")
local C = require("dbdash.render.charts.lib.common")

local M = {}

local nn = require("dbdash.util.null").nn

---The show fields the content depends on: all but the titles and the refresh settings.
function M.key(show)
  local k = {}
  for name, v in pairs(show) do
    if name ~= "title" and name ~= "subtitle" and name ~= "description" and name ~= "interval" then
      k[name] = v
    end
  end
  return k
end

local function ident(name)
  return type(name) == "string" and name:match("^[%a_][%w_-]*$") ~= nil
end

local function named(name, extra)
  local classes = vim.list_extend({}, extra or {})
  if ident(name) then
    classes[#classes + 1] = name
  end
  return { classes = classes, attrs = { name = tostring(name) } }
end

-- Models' helpers (the chart types' models use them) ------------------------------------

---Series names of an xy chart (as render/charts/lib/xy.lua collects them).
function M.xy_series(rs, show)
  if show.type == "scatter" or show.type == "bubble" then
    local xi = C.col(rs, nn(show.x_column), "x_column")
    local yi = C.col(rs, nn(show.y_column), "y_column")
    local ci = nn(show.color_column) and C.col(rs, show.color_column, "color_column")
    local seen, out = {}, {}
    for _, row in ipairs(rs.rows) do
      if C.num(row[xi]) and C.num(row[yi]) then
        local cat = ci and C.text(row[ci]) or ""
        if not seen[cat] then
          seen[cat] = true
          out[#out + 1] = cat ~= "" and cat or nn(show.y_column)
        end
      end
    end
    return out
  end
  if nn(show.series_column) then
    local _, long = C.long(rs, show)
    return vim.tbl_map(function(s)
      return s.label
    end, long)
  end
  return vim.tbl_map(function(s)
    return s.label
  end, C.series(rs, show))
end

---Bar chart: series names, and the categories in result order (before sorting).
function M.bar_model(rs, show)
  if nn(show.series_column) then
    local xaxis, long = C.long(rs, show)
    return vim.tbl_map(function(s)
      return s.label
    end, long), xaxis.labels
  end
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local series = C.series(rs, show)
  local cats = {}
  for _, row in ipairs(rs.rows) do
    if #series > 1 or C.num(row[series[1].index]) then
      cats[#cats + 1] = C.text(row[xi])
    end
  end
  return vim.tbl_map(function(s)
    return s.label
  end, series), cats
end

-- Elements ------------------------------------------------------------------------------

local function empty()
  return {}
end

---The parts of an item's element: one child of each tag (a bar's value, ...).
---@param tags string[]
function M.with_parts(tags)
  return function(node)
    for _, tag in ipairs(tags) do
      content.children(node, tag, { 1 }, empty)
    end
  end
end

M.named = named

---A group of items of a model, built as elements (render/charts/lib/groups.lua has those
---charts share; a chart type may give its own).
---@class dbdash.render.ContentGroup
---@field kind string the model's field with the items
---@field tag string their elements' tag
---@field legend boolean? the elements go into the chart's legend part
---@field fields fun(item: any, i: integer, model: table): dbdash.css.PartSpec classes, attrs
---@field parts (fun(node: dbdash.dom.Node, item: any, i: integer))? an element's children
---@field sig fun(item: any, i: integer, model: table): string the item's signature: a group
---  whose signatures did not change keeps its elements

---Build the elements of a model (a chart type's items) by its groups, in their order.
---@param groups dbdash.render.ContentGroup[]
---@return dbdash.dom.Node chart
function M.build(chart, model, groups)
  local legend
  for _, g in ipairs(groups) do
    if g.legend then
      legend = legend or require("dbdash.css").scope(chart):part("legend")
    end
  end
  local prev, sigs = chart.content_items or {}, chart.content_sigs or {}
  local items, new_sigs = {}, {}
  for _, g in ipairs(groups) do
    local list = model[g.kind] or {}
    local s = {}
    for i, it in ipairs(list) do
      s[i] = g.sig(it, i, model)
    end
    local sig = table.concat(s, "\1")
    new_sigs[g.kind] = sig
    if prev[g.kind] and sigs[g.kind] == sig then
      -- a new result of the same shape: the items' elements stay as they are (the
      -- values they show are read by layout from the result)
      items[g.kind] = prev[g.kind]
    else
      items[g.kind] = content.children(g.legend and legend or chart, g.tag, list, function(it, i)
        return g.fields(it, i, model)
      end, g.parts)
    end
  end
  chart.content_items, chart.content_sigs = items, new_sigs
  return chart
end

---A chart type's parts (its `parts`: render/content builds them with it) from its model,
---fun(rs, show) -> { <kind> = items, ... }, and its groups of items.
---@param model fun(rs: dbdash.db.ResultSet, show: table): table
---@param groups dbdash.render.ContentGroup[]
function M.parts(model, groups)
  return {
    key = M.key,
    build = function(chart, rs, show)
      local m = model(rs, show)
      -- the series turned off (show.hidden_series: the legend's toggle, view state)
      m.off = {}
      for _, name in ipairs(nn(show.hidden_series) or {}) do
        m.off[tostring(name)] = true
      end
      chart:set_attr("zoom", nn(show.zoom) ~= nil and "" or nil) -- (its keys: lib/zoom.lua)
      return M.build(chart, m, groups)
    end,
  }
end

return M
