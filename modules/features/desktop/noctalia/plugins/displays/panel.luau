--!strict
-- Per-output controls (power, mode, scale, rotation, adaptive sync),
-- two-monitor arrangements, game mode, kanshi profiles (direct rows +
-- context menu), wl-mirror, and the keep/revert bar.

local types = require("./types.luau")
type Output = types.Output
type Profile = types.Profile
type Snap = types.Snap

local SCALES = { 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 2.75, 3 }
local TRANSFORMS = { "normal", "90", "180", "270", "flipped", "flipped-90", "flipped-180", "flipped-270" }
local ARRANGEMENTS = {
  { "extend-right", "arrow-bar-right" },
  { "extend-left", "arrow-bar-left" },
  { "stack-above", "arrow-bar-to-up" },
  { "stack-below", "arrow-bar-to-down" },
  { "external-only", "device-desktop" },
  { "internal-only", "device-laptop" },
}

local tr = noctalia.tr
local snap: Snap? = nil
local isOpen = false
local newName = ""
-- Bumped after a save so the uncontrolled name input is recreated empty.
local inputGen = 0
local mirrorSource = ""
local mirrorDestination = ""

local function send(op: string, arg: any?)
  noctalia.state.set("cmd", { op = op, arg = arg, seq = noctalia.nowMs() })
end

local function fmtNum(n: number): string
  return (string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", ""))
end

local function formatRefresh(hz: number): string
  return (string.format("%.2f", hz):gsub("0+$", ""):gsub("%.$", "")) .. "Hz"
end

local function section(title: string, children: { UiNode }): UiNode
  table.insert(
    children,
    1,
    ui.label({ text = title, fontSize = 12, fontWeight = "bold", color = "on_surface_variant" })
  )
  return ui.column({ gap = 8, padding = 10, radius = 10, fill = "surface_variant/0.4" }, children)
end

local function field(label: string, control: UiNode): UiNode
  return ui.row({ gap = 8, align = "center" }, {
    ui.column({ width = 76 }, { ui.label({ text = label, fontSize = 12, color = "on_surface_variant" }) }),
    ui.column({ flexGrow = 1 }, { control }),
  })
end

local function litOutputs(s: Snap): { Output }
  local list: { Output } = {}
  for _, o in s.outputs do
    if o.enabled then
      table.insert(list, o)
    end
  end
  return list
end

local function isInternal(name: string): boolean
  local n = name:lower()
  return n:sub(1, 3) == "edp" or n:sub(1, 4) == "lvds" or n:sub(1, 3) == "dsi"
end

local function syncMirrorSelection(s: Snap?)
  if s == nil then
    return
  end
  local active = litOutputs(s)
  local function present(name: string): boolean
    for _, o in active do
      if o.name == name then
        return true
      end
    end
    return false
  end
  if #active == 0 then
    mirrorSource = ""
    mirrorDestination = ""
    return
  end
  if mirrorSource == "" or not present(mirrorSource) then
    local focused = noctalia.focusedOutputName()
    mirrorSource = if focused ~= nil and present(focused) then focused else active[1].name
  end
  if mirrorDestination == "" or not present(mirrorDestination) or mirrorDestination == mirrorSource then
    mirrorDestination = mirrorSource
    for _, o in active do
      if o.name ~= mirrorSource then
        mirrorDestination = o.name
        break
      end
    end
  end
end

local function outputCard(s: Snap, o: Output): UiNode
  local desc = noctalia.string.trim(o.make .. " " .. o.model)
  -- Refuse to switch off the last lit output; that would leave no screen.
  local isLast = o.enabled and #litOutputs(s) <= 1

  local cardHeader = ui.row({ gap = 8, align = "center" }, {
    ui.glyph({
      name = if isInternal(o.name) then "device-laptop" else if o.enabled then "device-desktop" else "device-desktop-off",
      size = 18,
      color = if o.enabled then "primary" else "on_surface_variant",
    }),
    ui.column({ gap = 0, flexGrow = 1 }, {
      ui.label({ text = o.name, fontSize = 14, fontWeight = "bold" }),
      ui.label({
        text = desc,
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 1,
        maxWidth = 320,
        visible = desc ~= "",
      }),
    }),
    ui.toggle({
      checked = o.enabled,
      enabled = not isLast,
      onChange = function(v: string)
        send("set", { name = o.name, enabled = v == "true" })
      end,
    }),
  })
  if not o.enabled then
    return ui.column({ key = "out-" .. o.name, gap = 8, padding = 10, radius = 10, fill = "surface_variant/0.4", opacity = 0.7 }, {
      cardHeader,
    })
  end

  local modeOpts: { string } = {}
  local seenRes: { [string]: boolean } = {}
  local modeIdx = 0
  for i, m in o.modes do
    local res = `{m.width}×{m.height}`
    local label = if not seenRes[res]
      then `{res}  {formatRefresh(m.refresh)}` .. (if m.preferred then " ★" else "")
      else `      {formatRefresh(m.refresh)}` .. (if m.preferred then " ★" else "")
    seenRes[res] = true
    table.insert(modeOpts, label)
    if m.key == o.mode then
      modeIdx = i - 1
    end
  end

  local scales = table.clone(SCALES)
  local matchedScale = false
  for _, v in scales do
    if math.abs(v - o.scale) < 0.001 then
      matchedScale = true
      break
    end
  end
  if not matchedScale then
    table.insert(scales, o.scale)
    table.sort(scales)
  end
  local scaleOpts: { string } = {}
  local scaleIdx = 0
  for i, v in scales do
    table.insert(scaleOpts, fmtNum(v) .. "×")
    if math.abs(v - o.scale) < 0.001 then
      scaleIdx = i - 1
    end
  end

  local rotOpts: { string } = {}
  for _, t in TRANSFORMS do
    table.insert(rotOpts, tr("transform." .. t))
  end

  local children: { UiNode } = {
    cardHeader,
    field(
      tr("panel.mode"),
      ui.select({
        key = o.name .. "-mode",
        options = modeOpts,
        selectedIndex = modeIdx,
        onChange = function(i: string)
          local m = o.modes[(tonumber(i) or 0) + 1]
          if m ~= nil and m.key ~= o.mode then
            send("set", { name = o.name, mode = m.key })
          end
        end,
      })
    ),
    field(
      tr("panel.scale"),
      ui.select({
        key = o.name .. "-scale",
        options = scaleOpts,
        selectedIndex = scaleIdx,
        onChange = function(i: string)
          local v = scales[(tonumber(i) or 0) + 1]
          if v ~= nil and math.abs(v - o.scale) > 0.001 then
            send("set", { name = o.name, scale = v })
          end
        end,
      })
    ),
    field(
      tr("panel.rotation"),
      ui.select({
        key = o.name .. "-rot",
        options = rotOpts,
        selectedIndex = (table.find(TRANSFORMS, o.transform) or 1) - 1,
        onChange = function(i: string)
          local t = TRANSFORMS[(tonumber(i) or 0) + 1]
          if t ~= nil and t ~= o.transform then
            send("set", { name = o.name, transform = t })
          end
        end,
      })
    ),
  }

  if o.adaptiveSync ~= nil then
    table.insert(
      children,
      ui.row({ gap = 8, align = "center" }, {
        ui.label({
          text = tr("panel.adaptive-sync"),
          fontSize = 12,
          color = "on_surface_variant",
          flexGrow = 1,
        }),
        ui.toggle({
          checked = o.adaptiveSync == true,
          onChange = function(v: string)
            send("set", { name = o.name, adaptiveSync = v == "true" })
          end,
        }),
      })
    )
  end

  table.insert(
    children,
    ui.label({ text = tr("panel.position", { x = o.x, y = o.y } :: any), fontSize = 11, color = "on_surface_variant" })
  )

  return ui.column({ key = "out-" .. o.name, gap = 8, padding = 10, radius = 10, fill = "surface_variant/0.4" }, children)
end

local function gamemodeSection(s: Snap): UiNode?
  local g = s.gamemode
  if not g.available then
    return nil
  end
  local detail = `{g.output} → {g.mode}`
  if g.umbriel then
    detail ..= ", HDR off"
  end
  return section(tr("panel.gamemode"), {
    ui.row({ align = "center", gap = 8 }, {
      ui.glyph({
        name = "device-gamepad-2",
        size = 18,
        color = if g.active then "primary" else "on_surface_variant",
      }),
      ui.label({ text = detail, fontSize = 12, color = "on_surface_variant", flexGrow = 1 }),
      ui.toggle({
        checked = g.active,
        onChange = function(v: string)
          send("gamemode", v == "true")
        end,
      }),
    }),
  })
end

local function arrangeSection(s: Snap): UiNode?
  local n = #s.outputs
  if n < 2 then
    return nil
  end
  if n > 2 then
    local children: { UiNode } = {
      ui.label({ text = tr("panel.many-monitors", { n = n } :: any), fontSize = 12, color = "on_surface_variant", maxWidth = 440 }),
    }
    if noctalia.commandExists("wdisplays") then
      table.insert(
        children,
        ui.button({
          text = tr("panel.open-wdisplays"),
          glyph = "external-link",
          controlSize = "sm",
          onClick = function()
            send("wdisplays")
            panel.close()
          end,
        })
      )
    end
    return section(tr("panel.arrange"), children)
  end

  local rows: { UiNode } = {}
  for i = 1, #ARRANGEMENTS, 2 do
    local cells: { UiNode } = {}
    for j = i, i + 1 do
      local a = ARRANGEMENTS[j]
      table.insert(
        cells,
        ui.button({
          text = tr("arrange." .. a[1]),
          glyph = a[2],
          variant = "outline",
          controlSize = "sm",
          contentAlign = "start",
          flexGrow = 1,
          onClick = function()
            send("arrange", a[1])
          end,
        })
      )
    end
    table.insert(rows, ui.row({ gap = 6 }, cells))
  end
  return section(tr("panel.arrange"), rows)
end

-- Context-menu callbacks are looked up by global name.
function onProfileMenu(action: string, name: any)
  if type(name) ~= "string" then
    return
  end
  if action == "switch" then
    send("kanshiSwitch", name)
  elseif action == "update" then
    send("kanshiSave", name)
  elseif action == "delete" then
    send("kanshiDelete", name)
  end
end

local function profileRow(s: Snap, p: Profile): UiNode
  local active = p.name == s.kanshi.active
  return ui.button({
    key = "p-" .. p.name,
    text = p.name .. (if p.managed then "" else "  [nix]"),
    glyph = if active then "check" else "point",
    variant = if active then "primary" else "ghost",
    contentAlign = "start",
    tooltip = tr("panel.profile-tooltip"),
    onClick = function()
      send("kanshiSwitch", p.name)
    end,
    onRightClick = function()
      panel.openContextMenu({
        items = {
          { kind = "header", label = p.name },
          { id = "switch", label = tr("menu.switch") },
          -- Only touch profiles we own; declarative profiles stay read-only.
          { id = "update", label = tr("menu.update"), enabled = p.managed },
          { id = "delete", label = tr("menu.delete"), enabled = p.managed },
        },
        onActivate = "onProfileMenu",
        context = p.name,
      })
    end,
  })
end

local render: () -> ()

local function kanshiSection(s: Snap): UiNode?
  local k = s.kanshi
  if not k.enabled then
    return nil
  end
  local children: { UiNode } = {
    ui.row({ align = "center", gap = 8 }, {
      ui.label({ text = tr("panel.kanshi"), fontSize = 12, fontWeight = "bold", color = "on_surface_variant", flexGrow = 1 }),
      ui.button({
        glyph = "refresh",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.kanshi-reload"),
        onClick = function()
          send("kanshiReload")
        end,
      }),
    }),
  }
  if not k.available then
    table.insert(children, ui.label({ text = tr("panel.kanshi-down"), fontSize = 12, color = "error", maxWidth = 440 }))
  end
  if not k.included then
    table.insert(children, ui.label({ text = tr("panel.kanshi-include"), fontSize = 12, color = "tertiary", maxWidth = 440 }))
  end
  if #k.profiles == 0 then
    table.insert(children, ui.label({ text = tr("panel.kanshi-empty"), fontSize = 12, color = "on_surface_variant" }))
  else
    for _, p in k.profiles do
      table.insert(children, profileRow(s, p))
    end
  end

  local function save()
    local name = noctalia.string.trim(newName)
    if name ~= "" then
      send("kanshiSave", name)
      newName = ""
      inputGen += 1
      render()
    end
  end

  table.insert(
    children,
    ui.row({ gap = 6, align = "center" }, {
      ui.input({
        key = "name-" .. inputGen,
        placeholder = tr("panel.profile-name"),
        controlSize = "sm",
        flexGrow = 1,
        onChange = function(v: string)
          newName = v
        end,
        onSubmit = function(v: string)
          newName = v
          save()
        end,
      }),
      ui.button({ text = tr("panel.save"), glyph = "device-floppy", controlSize = "sm", onClick = save }),
    })
  )
  return ui.column({ gap = 8, padding = 10, radius = 10, fill = "surface_variant/0.4" }, children)
end

local function mirrorSection(s: Snap): UiNode
  local m = s.mirror
  local active = litOutputs(s)
  local names: { string } = {}
  for _, o in active do
    table.insert(names, o.name)
  end

  local children: { UiNode } = {}
  if not m.available then
    table.insert(children, ui.label({ text = tr("panel.mirror-missing"), fontSize = 12, color = "error" }))
  elseif m.active then
    table.insert(
      children,
      ui.row({ align = "center", gap = 8 }, {
        ui.glyph({ name = "screen-share", size = 16, color = "primary" }),
        ui.label({
          text = `{m.source} → {m.destination}`,
          flexGrow = 1,
        }),
        ui.button({
          text = tr("panel.stop"),
          glyph = "player-stop",
          variant = "destructive",
          controlSize = "sm",
          onClick = function()
            send("mirrorStop")
          end,
        }),
      })
    )
  elseif #names < 2 then
    table.insert(children, ui.label({ text = tr("panel.mirror-need-two"), fontSize = 12, color = "on_surface_variant" }))
  else
    local sourceIndex, destIndex = 0, 0
    for i, n in names do
      if n == mirrorSource then
        sourceIndex = i - 1
      end
      if n == mirrorDestination then
        destIndex = i - 1
      end
    end
    table.insert(
      children,
      ui.row({ align = "center", gap = 6 }, {
        ui.select({
          key = "mirror-source",
          options = names,
          selectedIndex = sourceIndex,
          flexGrow = 1,
          onChange = function(_i: string, label: string?)
            if type(label) == "string" and label ~= "" then
              mirrorSource = label
              render()
            end
          end,
        }),
        ui.glyph({ name = "arrow-right", size = 14, color = "on_surface_variant" }),
        ui.select({
          key = "mirror-dest",
          options = names,
          selectedIndex = destIndex,
          flexGrow = 1,
          onChange = function(_i: string, label: string?)
            if type(label) == "string" and label ~= "" then
              mirrorDestination = label
              render()
            end
          end,
        }),
        ui.button({
          text = tr("panel.start"),
          glyph = "player-play",
          variant = "primary",
          controlSize = "sm",
          enabled = mirrorSource ~= mirrorDestination,
          onClick = function()
            send("mirrorStart", { source = mirrorSource, destination = mirrorDestination })
          end,
        }),
      })
    )
    if mirrorSource == mirrorDestination then
      table.insert(children, ui.label({ text = tr("panel.mirror-same"), fontSize = 12, color = "error" }))
    end
  end

  if m.error ~= "" then
    table.insert(children, ui.label({ text = m.error, fontSize = 12, color = "error" }))
  end

  return section(tr("panel.mirror"), children)
end

local function revertBar(s: Snap): UiNode
  return ui.row({ gap = 8, align = "center", padding = 10, radius = 10, fill = "error/0.15" }, {
    ui.glyph({ name = "clock-exclamation", size = 18, color = "error" }),
    ui.label({ text = tr("panel.revert-in", { n = s.revertLeft } :: any), fontSize = 13, flexGrow = 1 }),
    ui.button({
      text = tr("panel.revert"),
      variant = "secondary",
      controlSize = "sm",
      onClick = function()
        send("revert")
      end,
    }),
    ui.button({
      text = tr("panel.keep"),
      variant = "primary",
      controlSize = "sm",
      onClick = function()
        send("keep")
      end,
    }),
  })
end

render = function()
  if not isOpen then
    return
  end
  local s = snap
  local body: { UiNode } = {}
  local statusText = tr("panel.title")
  if s == nil or s.state == "loading" then
    table.insert(body, ui.label({ text = tr("panel.loading"), color = "on_surface_variant" }))
  else
    if s.state == "error" then
      statusText = tr("panel.query-failed")
      table.insert(body, ui.label({ text = s.error, color = "error", maxWidth = 440 }))
    else
      statusText = tr("panel.outputs-enabled", { lit = #litOutputs(s), total = #s.outputs } :: any)
    end
    for _, o in s.outputs do
      table.insert(body, outputCard(s, o))
    end
    local gm = gamemodeSection(s)
    if gm ~= nil then
      table.insert(body, gm)
    end
    local arr = arrangeSection(s)
    if arr ~= nil then
      table.insert(body, arr)
    end
    local ks = kanshiSection(s)
    if ks ~= nil then
      table.insert(body, ks)
    end
    table.insert(body, mirrorSection(s))
  end

  local headerButtons: { UiNode } = {
    ui.glyph({ name = "device-desktop", size = 20, color = "primary" }),
    ui.label({ text = statusText, fontSize = 15, fontWeight = "bold", flexGrow = 1 }),
  }
  if noctalia.commandExists("wdisplays") then
    table.insert(
      headerButtons,
      ui.button({
        glyph = "external-link",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.open-wdisplays"),
        onClick = function()
          send("wdisplays")
          panel.close()
        end,
      })
    )
  end
  table.insert(
    headerButtons,
    ui.button({
      glyph = "refresh",
      variant = "ghost",
      controlSize = "sm",
      tooltip = tr("panel.refresh"),
      onClick = function()
        send("refresh")
      end,
    })
  )
  table.insert(
    headerButtons,
    ui.button({
      glyph = "settings",
      variant = "ghost",
      controlSize = "sm",
      tooltip = tr("panel.settings"),
      onClick = function()
        noctalia.openSettings()
      end,
    })
  )
  table.insert(
    headerButtons,
    ui.button({
      glyph = "x",
      variant = "ghost",
      controlSize = "sm",
      tooltip = tr("panel.close"),
      onClick = function()
        panel.close()
      end,
    })
  )

  local root: { UiNode } = { ui.row({ gap = 6, align = "center" }, headerButtons) }
  if s ~= nil and s.revertLeft > 0 then
    table.insert(root, revertBar(s))
  end
  table.insert(root, ui.scroll({ gap = 10, flexGrow = 1 }, body))
  panel.render(ui.column({ gap = 10, padding = 14, flexGrow = 1 }, root))
end

noctalia.state.watch("snap", function(v: any)
  if type(v) == "table" then
    snap = v
    syncMirrorSelection(snap)
    render()
  end
end)

function onOpen()
  isOpen = true
  snap = noctalia.state.get("snap")
  syncMirrorSelection(snap)
  send("refresh")
  render()
end

function onClose()
  isOpen = false
end
