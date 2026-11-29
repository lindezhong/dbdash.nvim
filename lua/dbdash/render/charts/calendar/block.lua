-- A calendar as a grid of days: a column per week, a row per weekday, each day a block in
-- the color of its value (a GitHub contribution graph):
--        Nov         Dec
--   Mon  ■ ■ · ■ ■ ■ ■ ■ ■
--        ■ ■ ■ ■ · ■ ■ ■ ■
--   Wed  ■ · ■ ■ ■ ■ ■ ■
--   ...
--   0 █████████ 12
-- Days without data are cell.empty { content: "·" }. When the weeks do not fit, the latest
-- ones show.
local R = require("dbdash.render.charts.calendar.render")

local M = { name = "block" }

function M.render(rs, show, ctx)
  return R.render(rs, show, ctx, {
    lines = 7,
    cw = 2,
    ---The text and group of line `r`, week `w`.
    cell = function(days, w, r, color_of, empty)
      local d = days.start + w * 7 + r
      if d < days.first or d > days.last then
        return "  "
      end
      local c = color_of(d)
      if c then
        return "■ ", ctx.color(c)
      end
      return empty.text .. " ", empty.group
    end,
    label_row = function(r)
      return r % 2 == 0 and r < 6 and r or nil
    end,
  })
end

return M
