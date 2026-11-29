-- A calendar with "▀": a column per week, two days per character (foreground the upper
-- day, background the lower one), so the seven days of a week take four lines and twice
-- the weeks fit.
local R = require("dbdash.render.charts.calendar.render")

local M = { name = "halfblock" }

function M.render(rs, show, ctx)
  return R.render(rs, show, ctx, {
    lines = 4,
    cw = 1,
    cell = function(days, w, r, color_of, empty)
      local function at(k)
        local d = days.start + w * 7 + k
        if k > 6 or d < days.first or d > days.last then
          return nil, false
        end
        return color_of(d), true
      end
      local top, in_top = at(2 * r)
      local bottom, in_bottom = at(2 * r + 1)
      if top and bottom then
        return "▀", ctx.color(top .. " on " .. bottom)
      elseif top then
        return "▀", ctx.color(top)
      elseif bottom then
        return "▄", ctx.color(bottom)
      elseif in_top or in_bottom then
        return empty.text, empty.group
      end
      return " "
    end,
    label_row = function(r)
      return r * 2 < 7 and r * 2 or nil
    end,
  })
end

return M
