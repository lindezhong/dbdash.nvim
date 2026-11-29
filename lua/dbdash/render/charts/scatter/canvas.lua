-- scatter chart on a pixel canvas (braille by default; chart { canvas } picks another).
local M = {
  name = "canvas",
  render = function(rs, show, ctx)
    return require("dbdash.render.charts.lib.xy").render(rs, show, ctx, "scatter")
  end,
}

return M
