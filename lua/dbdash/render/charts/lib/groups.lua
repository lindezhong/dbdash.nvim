-- Groups of items charts share (render/content/chart.lua builds them): series, the
-- legend's items, marks and bars. A chart type lists its groups in its parts, in the order
-- of its elements; groups only one type has are its own (heatmap's cells, stat's stats).
local chart = require("dbdash.render.content.chart")
local nn = require("dbdash.util.null").nn

local M = {}

---series[name] (.other: a pie's rest), each with one child of each of `tags`.
---@param tags string[] the parts of a series (point; a box's value, outlier, mean)
---@return dbdash.render.ContentGroup
function M.series(tags)
  return {
    kind = "series",
    tag = "series",
    fields = function(name, i, model)
      return chart.named(name, model.other and model.other[i] and { "other" } or nil)
    end,
    parts = #tags > 0 and chart.with_parts(tags) or nil,
    sig = function(name, i, model)
      return tostring(name) .. (model.other and model.other[i] and "\2o" or "")
    end,
  }
end

---legend > legend-item[name], each with one child of each of `tags`.
---@param tags string[]? the parts of an item (a pie's label, value, percent)
---@return dbdash.render.ContentGroup
function M.legend(tags)
  return {
    kind = "legend",
    tag = "legend-item",
    legend = true,
    fields = function(name)
      return chart.named(name)
    end,
    parts = tags and chart.with_parts(tags) or nil,
    sig = tostring,
  }
end

---mark[label] (.class): mark_lines.
---@return dbdash.render.ContentGroup
function M.marks()
  return {
    kind = "marks",
    tag = "mark",
    fields = function(m)
      return {
        classes = nn(m.class) and { m.class } or {},
        attrs = { label = tostring(nn(m.label) or nn(m.value) or "") },
      }
    end,
    sig = function(m)
      return tostring(nn(m.class)) .. "\2" .. tostring(nn(m.label) or nn(m.value))
    end,
  }
end

---bar[category][series] > value.
---@return dbdash.render.ContentGroup
function M.bars()
  return {
    kind = "bars",
    tag = "bar",
    fields = function(b)
      local f = chart.named(b.category)
      f.attrs = { category = tostring(b.category), series = tostring(b.series) }
      return f
    end,
    parts = chart.with_parts({ "value" }),
    sig = function(b)
      return tostring(b.category) .. "\2" .. tostring(b.series)
    end,
  }
end

return M
