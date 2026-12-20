--!strict
-- Watches fprintd on the system D-Bus and drives the cue overlay via
-- noctalia.state "cue".
-- Example gdbus monitor lines:
--   /net/reactivated/Fprint/Device/0: net.reactivated.Fprint.Device.VerifyFingerSelected ('right-index-finger',)
--   /net/reactivated/Fprint/Device/0: net.reactivated.Fprint.Device.VerifyStatus ('verify-match', true)
-- IPC:
--   noctalia msg plugin fosskar/fprint-notify:service all test
--   noctalia msg plugin fosskar/fprint-notify:service all clear

local types = require("./types.luau")
type Cue = types.Cue

local PANEL = "fosskar/fprint-notify:cue"
local MAX_BACKOFF_SEC = 30
local STABLE_RUN_SEC = 10
local OPEN_GUARD_SEC = 2

local showSuccess = true
local staleTimeout = 30
local resultDuration = 2

local cue: Cue? = nil
local expiresAt = 0
local isOpen = false
local openingUntil = 0
local attempts = 0
local startedAt = 0
local backoffSec = 1
local restartAt: number? = nil
local missingGdbusLogged = false

local function loadConfig()
  showSuccess = noctalia.getConfig("show_success") ~= false
  local stale = tonumber(noctalia.getConfig("stale_timeout")) or 30
  staleTimeout = math.max(5, math.min(600, stale))
  local dur = tonumber(noctalia.getConfig("result_duration")) or 2
  resultDuration = math.max(1, math.min(10, dur))
end

local function capitalize(s: string): string
  if s == "" then
    return ""
  end
  return s:sub(1, 1):upper() .. s:sub(2)
end

local function formatFinger(finger: string): string
  local trimmed = noctalia.string.trim(finger)
  if trimmed == "" or trimmed == "any" then
    return ""
  end
  return capitalize((trimmed:gsub("%-", " ")))
end

local function retryTitle(result: string): string
  if result == "verify-retry-scan" then
    return noctalia.tr("status.retry-scan")
  elseif result == "verify-swipe-too-short" then
    return noctalia.tr("status.swipe-too-short")
  elseif result == "verify-finger-not-centered" then
    return noctalia.tr("status.not-centered")
  elseif result == "verify-remove-and-retry" then
    return noctalia.tr("status.remove-and-retry")
  end
  return capitalize((result:gsub("^verify%-", ""):gsub("%-", " ")))
end

local function publish(nextCue: Cue?, ttl: number)
  local now = os.time()
  cue = nextCue
  expiresAt = if nextCue ~= nil then now + ttl else 0
  if nextCue == nil then
    openingUntil = 0
  end
  noctalia.state.set("cue", nextCue)
  -- The panel closes itself when cue becomes nil; only open it here.
  if nextCue ~= nil and not isOpen and now >= openingUntil then
    openingUntil = now + OPEN_GUARD_SEC
    noctalia.togglePanel(PANEL)
  end
end

noctalia.state.watch("open", function(open: any)
  isOpen = open == true
  if isOpen then
    openingUntil = 0
  end
end)

local function onStarted(finger: string)
  attempts = 0
  publish({
    kind = "waiting",
    title = noctalia.tr("touch-sensor"),
    body = formatFinger(finger),
    badge = "",
  }, staleTimeout)
end

local function onStatus(result: string, done: boolean)
  if not done then
    attempts += 1
    publish({
      kind = "retry",
      title = retryTitle(result),
      body = noctalia.tr("try-again"),
      badge = noctalia.tr("attempt", { n = attempts } :: any),
    }, staleTimeout)
  elseif result == "verify-match" then
    attempts = 0
    if showSuccess then
      publish({
        kind = "success",
        title = noctalia.tr("authenticated"),
        body = "",
        badge = "",
      }, resultDuration)
    else
      publish(nil, 0)
    end
  elseif result == "verify-no-match" then
    attempts = 0
    publish({
      kind = "fail",
      title = noctalia.tr("not-recognized"),
      body = "",
      badge = "",
    }, resultDuration)
  else
    -- Disconnected / unknown error: PAM reports the details in the terminal.
    attempts = 0
    publish(nil, 0)
  end
end

local function onLine(line: string)
  if line == "__exit" then
    local now = os.time()
    if now - startedAt >= STABLE_RUN_SEC then
      backoffSec = 1
    end
    restartAt = now + backoffSec
    backoffSec = math.min(MAX_BACKOFF_SEC, backoffSec * 2)
    return
  end
  if line:find("VerifyFingerSelected", 1, true) then
    onStarted(line:match("%('([^']+)'") or "")
  elseif line:find("VerifyStatus", 1, true) then
    local result, done = line:match("%('([^']+)',%s*(%a+)%)")
    if result ~= nil then
      onStatus(result, done == "true")
    end
  end
end

local function startMonitor()
  if not noctalia.commandExists("gdbus") then
    if not missingGdbusLogged then
      missingGdbusLogged = true
      noctalia.log("fprint-notify: gdbus not found on PATH; cannot monitor fprintd")
    end
    restartAt = nil
    return
  end
  restartAt = nil
  startedAt = os.time()
  -- No --object-path: watch every reader without enumerating devices first.
  noctalia.runStream("gdbus monitor --system --dest net.reactivated.Fprint; echo __exit", onLine)
end

function onConfigChanged()
  loadConfig()
end

function onIpc(event: string, _payload: string?)
  if event == "test" then
    attempts = 0
    publish({
      kind = "waiting",
      title = noctalia.tr("touch-sensor"),
      body = "Right index finger",
      badge = "",
    }, 5)
  elseif event == "clear" then
    attempts = 0
    publish(nil, 0)
  else
    noctalia.log("fprint-notify: unknown ipc event: " .. tostring(event))
  end
end

function update()
  local now = os.time()
  if restartAt ~= nil and now >= restartAt then
    startMonitor()
  end
  -- Clear cues left behind by a crashed PAM client or expired result toast.
  if cue ~= nil and now >= expiresAt then
    if cue.kind == "waiting" or cue.kind == "retry" then
      noctalia.log("fprint-notify: verify timed out, clearing cue")
    end
    attempts = 0
    publish(nil, 0)
  end
end

loadConfig()
noctalia.setUpdateInterval(500)
startMonitor()
