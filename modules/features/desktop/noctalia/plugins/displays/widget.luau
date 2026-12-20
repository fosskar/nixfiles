--!strict
-- Bar indicator with lit output count, revert countdown, hotplug flash, and
-- mirror status. Left click toggles the panel; right click confirms a pending
-- revert or refreshes; middle click stops an active mirror.

local types = require("./types.luau")
type Snap = types.Snap

local HOTPLUG_FLASH_MS = 4000

local snap: Snap? = nil

local function send(op: string, arg: any?)
  noctalia.state.set("cmd", { op = op, arg = arg, seq = noctalia.nowMs() })
end

local function render()
  local s = snap
  if s == nil then
    barWidget.setGlyph("loader")
    return
  end

  local lit = 0
  local rows = {}
  for _, o in s.outputs do
    if o.enabled then
      lit += 1
      local val = `{o.mode} ×{o.scale}`
      table.insert(rows, { key = o.name, value = val })
    else
      table.insert(rows, { key = o.name, value = noctalia.tr("panel.off") })
    end
  end
  if s.kanshi.enabled and s.kanshi.active ~= "" then
    table.insert(rows, { key = noctalia.tr("panel.kanshi"), value = s.kanshi.active })
  end
  if s.mirror.active then
    table.insert(rows, { key = noctalia.tr("panel.mirror"), value = `{s.mirror.source} → {s.mirror.destination}` })
  end
  if s.revertLeft > 0 then
    table.insert(rows, { key = noctalia.tr("panel.pending"), value = noctalia.tr("panel.revert-in", { n = s.revertLeft } :: any) })
  end

  local color = noctalia.getConfig("icon_color")
  if type(color) ~= "string" or color == "" then
    color = "primary"
  end
  local flashing = noctalia.nowMs() - s.hotplugMs < HOTPLUG_FLASH_MS

  if s.state == "error" then
    barWidget.setGlyph("device-desktop-exclamation")
    color = "error"
    barWidget.setTooltip(s.error)
  elseif s.mirror.active then
    barWidget.setGlyph("screen-share")
    barWidget.setTooltip(rows)
  else
    barWidget.setGlyph(if lit > 1 then "devices-pc" else "device-desktop")
    barWidget.setTooltip(rows)
  end

  if s.revertLeft > 0 then
    color = "error"
    barWidget.setText(`{s.revertLeft}s`)
  else
    if flashing then
      color = "tertiary"
    end
    barWidget.setText(if lit > 1 then tostring(lit) else "")
  end

  barWidget.setGlyphColor(color)
  barWidget.setColor(color)
end

noctalia.state.watch("snap", function(v: any)
  if type(v) == "table" then
    snap = v
    render()
  end
end)

function onClick()
  send("toggle")
end

function onRightClick()
  if snap ~= nil and snap.revertLeft > 0 then
    send("keep")
  else
    send("refresh")
  end
end

function onMiddleClick()
  if snap ~= nil and snap.mirror.active then
    send("mirrorStop")
  end
end

-- Ends the hotplug flash without waiting for the next snapshot.
function update()
  render()
end

noctalia.setUpdateInterval(1000)
snap = noctalia.state.get("snap")
render()
