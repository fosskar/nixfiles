--!strict
-- Renders the service's "cue" overlay and closes itself when cleared.

local types = require("./types.luau")
type Cue = types.Cue

local function styleFor(kind: string): (string, string, string)
  if kind == "success" then
    return "circle-check", "primary", "primary/0.15"
  elseif kind == "fail" then
    return "circle-x", "error", "error/0.15"
  elseif kind == "retry" then
    return "alert-triangle", "tertiary", "tertiary/0.15"
  end
  return "fingerprint", "primary", "primary/0.12"
end

local function render(cue: any)
  if type(cue) ~= "table" then
    panel.close()
    return
  end
  local c: Cue = cue
  local glyph, color, fill = styleFor(c.kind)

  local titleRowChildren: { UiNode } = {
    ui.label({ text = c.title, fontSize = 15, fontWeight = "bold", flexGrow = 1, maxLines = 1 }),
  }
  if c.badge ~= "" then
    table.insert(
      titleRowChildren,
      ui.row({ padding = 4, radius = 6, fill = fill, align = "center" }, {
        ui.label({ text = c.badge, fontSize = 11, fontWeight = "bold", color = color }),
      })
    )
  end

  local textChildren: { UiNode } = {
    ui.row({ gap = 8, align = "center" }, titleRowChildren),
  }
  if c.body ~= "" then
    table.insert(textChildren, ui.label({ text = c.body, fontSize = 12, color = "on_surface_variant", maxLines = 1 }))
  end

  panel.render(ui.row({ gap = 12, padding = 12, align = "center", flexGrow = 1 }, {
    ui.row({ padding = 8, radius = 12, fill = fill, align = "center" }, {
      ui.glyph({ name = glyph, size = 26, color = color }),
    }),
    ui.column({ gap = 2, flexGrow = 1 }, textChildren),
  }))
end

noctalia.state.watch("cue", render)

function onOpen()
  noctalia.state.set("open", true)
  render(noctalia.state.get("cue"))
end

function onClose()
  noctalia.state.set("open", false)
end
