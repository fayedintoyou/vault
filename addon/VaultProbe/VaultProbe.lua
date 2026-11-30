-- Vault Probe: Phase 0 diagnostics for Vault. It records what WoW Forever's guild bank API actually
-- returns, which events fire and when, and how big an export the game lets you copy out. Everything goes
-- into VaultProbeDB (SavedVariables), which is what comes back for the ADR. It reads; it never moves items
-- or gold. Commands: /vprobe help.

local ADDON = ...
local PREFIX = "VaultProbe"
local MAX_EVENTS = 3000
local MAX_SNAPSHOTS = 40
local MAX_CAPTURES = 200
local STEP_SECONDS = 1.5 -- wait after a query before reading what it brought

local db
local state = { bankOpen = false, snapping = false, lastAutoQuery = 0 }

local function say(fmt, ...)
  print("|cffffb35cvault probe|r " .. string.format(fmt, ...))
end

local function now()
  return { server = GetServerTime and GetServerTime() or nil, epoch = time(), uptime = GetTime() }
end

local function pack(...)
  return { n = select("#", ...), ... }
end

-- "C_ChatInfo.SendAddonMessage" -> the value, or nil.
local function lookup(path)
  local v = _G
  for part in path:gmatch("[^.]+") do
    if type(v) ~= "table" then return nil end
    v = v[part]
  end
  return v
end

-- Calls an API by name and keeps every return value, or says it's missing or raised an error.
local function call(name, ...)
  local f = lookup(name)
  if type(f) ~= "function" then return { missing = true, n = 0 } end
  local r = pack(pcall(f, ...))
  if not r[1] then return { error = tostring(r[2]), n = 0 } end
  local out = { n = r.n - 1 }
  for i = 2, r.n do out[i - 1] = r[i] end
  return out
end

local function trim(list, max)
  while #list > max do table.remove(list, 1) end
end

---------------------------------------------------------------------------------------------------------
-- The API surface
---------------------------------------------------------------------------------------------------------

local API_NAMES = {
  -- guild bank: tabs, items, logs, money
  "QueryGuildBankTab", "QueryGuildBankLog", "QueryGuildBankMoneyLog", "QueryGuildBankText",
  "GetNumGuildBankTabs", "GetGuildBankTabInfo", "GetCurrentGuildBankTab", "SetCurrentGuildBankTab",
  "GetGuildBankItemInfo", "GetGuildBankItemLink", "GetNumGuildBankTransactions", "GetGuildBankTransaction",
  "GetNumGuildBankMoneyTransactions", "GetGuildBankMoneyTransaction", "GetGuildBankMoney",
  "GetGuildBankWithdrawMoney", "CanWithdrawGuildBankMoney", "CanGuildBankRepair", "GetGuildBankText",
  "GetGuildBankTabPermissions", "GetGuildBankBonusDepositMoney", "CanEditGuildBankTabInfo",
  "C_GuildBank", "C_GuildBank.QueryGuildBankLog", "C_GuildBank.GetGuildBankTransaction",
  "C_GuildBank.FetchNumGuildBankTabs", "C_GuildBank.FetchGuildBankItemInfo",
  -- guild and rank
  "GetGuildInfo", "GetGuildRosterInfo", "GuildControlGetRankName", "GuildControlGetNumRanks",
  "C_GuildInfo.GuildRoster", "C_GuildInfo.CanViewOfficerNote", "IsGuildLeader", "CanEditOfficerNote",
  -- addon messaging
  "C_ChatInfo.RegisterAddonMessagePrefix", "C_ChatInfo.SendAddonMessage", "C_ChatInfo.SendAddonMessageLogged",
  "C_ChatInfo.IsAddonMessagePrefixRegistered", "SendAddonMessage", "RegisterAddonMessagePrefix",
  -- encoding, for the export string
  "C_EncodingUtil", "C_EncodingUtil.SerializeJSON", "C_EncodingUtil.DeserializeJSON",
  "C_EncodingUtil.CompressString", "C_EncodingUtil.DecompressString",
  "C_EncodingUtil.EncodeBase64", "C_EncodingUtil.DecodeBase64", "C_EncodingUtil.SerializeCBOR",
  -- time
  "GetServerTime", "C_DateAndTime.GetCurrentCalendarTime", "C_DateAndTime.GetServerTimeLocal",
  "GetGameTime",
  -- items
  "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.GetItemNameByID", "C_Item.RequestLoadItemDataByID",
  "GetItemInfo", "GetItemInfoInstant", "GetItemIcon",
  -- frames and identity
  "C_PlayerInteractionManager", "GetBuildInfo", "GetNormalizedRealmName", "GetRealmName", "UnitGUID",
}

local CONSTANT_NAMES = {
  "MAX_GUILDBANK_TABS", "MAX_GUILDBANK_SLOTS_PER_TAB", "MAX_TRANSACTIONS_SHOWN", "MAX_GUILDBANK_TRANSACTIONS",
  "NUM_GUILDBANK_ICONS_SHOWN", "Enum.PlayerInteractionType.GuildBanker", "Enum.CompressionMethod",
  "Enum.Base64Variant", "Enum.SendAddonMessageResult",
}

local function surveyApi()
  local found, missing = {}, {}
  for _, name in ipairs(API_NAMES) do
    local v = lookup(name)
    if v == nil then missing[#missing + 1] = name else found[name] = type(v) end
  end
  local constants = {}
  for _, name in ipairs(CONSTANT_NAMES) do
    local v = lookup(name)
    if type(v) == "table" then
      local copy = {}
      for k, x in pairs(v) do copy[tostring(k)] = x end
      constants[name] = copy
    else
      constants[name] = v
    end
  end
  db.api = { at = now(), build = pack(GetBuildInfo()), found = found, missing = missing, constants = constants }
  return db.api
end

---------------------------------------------------------------------------------------------------------
-- Events: everything the bank, the guild and addon messages send, with the time it arrived
---------------------------------------------------------------------------------------------------------

local EVENTS = {
  "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANKLOG_UPDATE",
  "GUILDBANK_UPDATE_MONEY", "GUILDBANK_UPDATE_WITHDRAWMONEY", "GUILDBANK_UPDATE_TABS", "GUILDBANK_UPDATE_TEXT",
  "GUILDBANK_ITEM_LOCK_CHANGED", "GUILDBANK_TEXT_CHANGED",
  "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
  "PLAYER_GUILD_UPDATE", "GUILD_RANKS_UPDATE", "GUILD_ROSTER_UPDATE",
  "CHAT_MSG_ADDON", "CHAT_MSG_ADDON_LOGGED", "PLAYER_LOGOUT",
}

-- Events this client doesn't know raise an error on RegisterEvent; that's an answer too.
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")

local function guildBankerType()
  return lookup("Enum.PlayerInteractionType.GuildBanker")
end

local captureLogs, snapshot -- defined below

local function onEvent(_, event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    VaultProbeDB = VaultProbeDB or {}
    db = VaultProbeDB
    db.version = 1
    db.events = db.events or {}
    db.snapshots = db.snapshots or {}
    db.captures = db.captures or {}
    db.notes = db.notes or {}
    db.registered = {}
    for _, e in ipairs(EVENTS) do
      local ok, err = pcall(frame.RegisterEvent, frame, e)
      db.registered[e] = ok and true or tostring(err)
    end
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
      db.prefixRegistered = pack(pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX))
    end
    db.loadedAt = now()
    db.bigCheck = db.big and #db.big or nil
    return
  end
  if not db then return end
  if (event == "CHAT_MSG_ADDON" or event == "CHAT_MSG_ADDON_LOGGED") and ... ~= PREFIX then return end
  local args = pack(...)
  if event == "CHAT_MSG_ADDON" then args[2] = #tostring(args[2]) .. " chars: " .. tostring(args[2]):sub(1, 40) end
  db.events[#db.events + 1] = { at = now(), event = event, args = args, bankOpen = state.bankOpen }
  trim(db.events, MAX_EVENTS)

  if event == "GUILDBANKFRAME_OPENED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and ... == guildBankerType()) then
    state.bankOpen = true
    if db.watch then C_Timer.After(2, function() snapshot("auto-open") end) end
  elseif event == "GUILDBANKFRAME_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and ... == guildBankerType()) then
    state.bankOpen = false
  elseif db.watch and event == "GUILDBANKLOG_UPDATE" then
    captureLogs("log-update")
  elseif db.watch and (event == "GUILDBANKBAGSLOTS_CHANGED" or event == "GUILDBANK_UPDATE_MONEY") then
    -- Something moved. Ask for the log again, at most every 3 seconds, to see how soon it shows.
    if GetTime() - state.lastAutoQuery > 3 then
      state.lastAutoQuery = GetTime()
      C_Timer.After(1, function()
        local tab = call("GetCurrentGuildBankTab")[1]
        if tab then call("QueryGuildBankLog", tab) end
        call("QueryGuildBankLog", (MAX_GUILDBANK_TABS or 6) + 1)
        db.captures[#db.captures + 1] = { at = now(), kind = "requery", tab = tab, after = event }
      end)
    end
  end
end
frame:SetScript("OnEvent", onEvent)

---------------------------------------------------------------------------------------------------------
-- Reading the bank
---------------------------------------------------------------------------------------------------------

local function moneyTab()
  return (MAX_GUILDBANK_TABS or 6) + 1
end

local function readLog(tab)
  local count = call("GetNumGuildBankTransactions", tab)
  local log = {}
  for i = 1, (tonumber(count[1]) or 0) do log[i] = call("GetGuildBankTransaction", tab, i) end
  return count, log
end

local function readMoneyLog()
  local count = call("GetNumGuildBankMoneyTransactions")
  local log = {}
  for i = 1, (tonumber(count[1]) or 0) do log[i] = call("GetGuildBankMoneyTransaction", i) end
  return count, log
end

local function readTab(tab, before)
  local t = { tab = tab, at = now(), info = call("GetGuildBankTabInfo", tab), before = before, slots = {} }
  t.logCount, t.log = readLog(tab)
  for slot = 1, (MAX_GUILDBANK_SLOTS_PER_TAB or 98) do
    local info = call("GetGuildBankItemInfo", tab, slot)
    local link = call("GetGuildBankItemLink", tab, slot)[1]
    if link or (tonumber(info[2]) or 0) > 0 then t.slots[#t.slots + 1] = { slot = slot, link = link, info = info } end
  end
  return t
end

-- What the client knows about the items it saw: decides where names and categories come from.
local function readItems(snap)
  local seen, items = {}, {}
  for _, t in ipairs(snap.tabs) do
    for _, s in ipairs(t.slots) do
      if s.link and not seen[s.link] and #items < 25 then
        seen[s.link] = true
        items[#items + 1] = {
          link = s.link,
          instant = call("C_Item.GetItemInfoInstant", s.link),
          info = call("C_Item.GetItemInfo", s.link),
          legacy = call("GetItemInfo", s.link),
        }
      end
    end
  end
  return items
end

-- Asks for every tab and the money log, one at a time, and reads each a moment later. Before asking, it
-- also reads what the client already had, so a remote attempt shows cached data apart from fresh data.
function snapshot(label)
  if state.snapping then say("a snapshot is already running") return end
  state.snapping = true
  local snap = {
    label = label or "manual", at = now(), bankOpen = state.bankOpen,
    player = UnitName("player"), realm = call("GetNormalizedRealmName")[1], guild = call("GetGuildInfo", "player"),
    numTabs = call("GetNumGuildBankTabs"), money = {}, tabs = {},
  }
  local numTabs = tonumber(snap.numTabs[1]) or 0
  say("snapshot '%s': %d tab(s), bank %s", snap.label, numTabs, state.bankOpen and "open" or "closed")

  local function finish()
    snap.money.balance = call("GetGuildBankMoney")
    snap.money.withdraw = call("GetGuildBankWithdrawMoney")
    snap.money.canWithdraw = call("CanWithdrawGuildBankMoney")
    snap.money.logCount, snap.money.log = readMoneyLog()
    snap.money.tabStyleCount, snap.money.tabStyleLog = readLog(moneyTab())
    snap.items = readItems(snap)
    snap.doneAt = now()
    db.snapshots[#db.snapshots + 1] = snap
    trim(db.snapshots, MAX_SNAPSHOTS)
    state.snapping = false
    local entries = 0
    for _, t in ipairs(snap.tabs) do entries = entries + (tonumber(t.logCount[1]) or 0) end
    say("snapshot '%s' saved: %d log entries over %d tab(s), %d money entries, %d item(s) looked up",
      snap.label, entries, #snap.tabs, tonumber(snap.money.logCount[1]) or 0, #snap.items)
  end

  local function step(tab)
    if tab > numTabs then
      snap.money.before = { count = call("GetNumGuildBankMoneyTransactions"), balance = call("GetGuildBankMoney") }
      snap.money.query = call("QueryGuildBankLog", moneyTab())
      snap.money.queryMoneyLog = call("QueryGuildBankMoneyLog")
      C_Timer.After(STEP_SECONDS, finish)
      return
    end
    local before = { logCount = call("GetNumGuildBankTransactions", tab), link1 = call("GetGuildBankItemLink", tab, 1) }
    local queried = { tab = call("QueryGuildBankTab", tab), log = call("QueryGuildBankLog", tab) }
    C_Timer.After(STEP_SECONDS, function()
      local t = readTab(tab, before)
      t.queried = queried
      snap.tabs[#snap.tabs + 1] = t
      step(tab + 1)
    end)
  end
  step(1)
end

-- Watch mode: on each GUILDBANKLOG_UPDATE, the newest entries of the open tab and of the money log.
function captureLogs(kind)
  local tab = call("GetCurrentGuildBankTab")[1]
  local c = { at = now(), kind = kind, tab = tab }
  if tab then
    local count, log = readLog(tab)
    c.count, c.first, c.last = count, log[1], log[#log]
  end
  local mcount, mlog = readMoneyLog()
  c.moneyCount, c.moneyFirst, c.moneyLast = mcount, mlog[1], mlog[#mlog]
  db.captures[#db.captures + 1] = c
  trim(db.captures, MAX_CAPTURES)
end

---------------------------------------------------------------------------------------------------------
-- Export: JSON, deflate, base64, the way Phase 1's export would make it
---------------------------------------------------------------------------------------------------------

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encode(v, out)
  local t = type(v)
  if t == "nil" then
    out[#out + 1] = "null"
  elseif t == "boolean" then
    out[#out + 1] = tostring(v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      out[#out + 1] = "null"
    elseif v == math.floor(v) and math.abs(v) < 2 ^ 53 then
      out[#out + 1] = string.format("%.0f", v)
    else
      out[#out + 1] = string.format("%.17g", v)
    end
  elseif t == "string" then
    out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c)
      return ESCAPES[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif t == "table" then
    local n, count = #v, 0
    for _ in pairs(v) do count = count + 1 end
    if count == n and n > 0 then
      out[#out + 1] = "["
      for i = 1, n do
        if i > 1 then out[#out + 1] = "," end
        encode(v[i], out)
      end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      local first = true
      for k, x in pairs(v) do
        if not first then out[#out + 1] = "," end
        first = false
        encode(tostring(k), out)
        out[#out + 1] = ":"
        encode(x, out)
      end
      out[#out + 1] = "}"
    end
  else
    out[#out + 1] = "null"
  end
end

local function toJson(v)
  local out = {}
  encode(v, out)
  return table.concat(out)
end

-- "VP1:<compression>:<payload>". The paste check page reads all of these forms.
local function exportString(value)
  local report = { at = now() }
  local json = toJson(value)
  report.jsonChars = #json
  local E = C_EncodingUtil
  if not (E and E.CompressString and E.EncodeBase64) then
    report.method = "json"
    db.lastExport = report
    return "VP1:json:" .. json, report
  end
  local methods = Enum.CompressionMethod or {}
  for _, name in ipairs({ "Deflate", "Zlib", "Gzip" }) do
    if methods[name] ~= nil then
      local ok, packed = pcall(E.CompressString, json, methods[name])
      if ok and packed then
        local ok64, b64 = pcall(E.EncodeBase64, packed)
        if ok64 and b64 then
          report.method, report.compressedBytes, report.base64Chars = name:lower(), #packed, #b64
          db.lastExport = report
          return "VP1:" .. name:lower() .. ":" .. b64, report
        end
        report["error" .. name] = tostring(b64)
      else
        report["error" .. name] = tostring(packed)
      end
    end
  end
  report.method = "json"
  db.lastExport = report
  return "VP1:json:" .. json, report
end

---------------------------------------------------------------------------------------------------------
-- The copy box, and the test strings that check what survives copy and paste
---------------------------------------------------------------------------------------------------------

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- Park-Miller over the base64 alphabet: docs/phase0/paste-check.html makes the same string from N.
local function testString(length)
  local s, bytes = 1, {}
  for i = 1, length do
    s = (s * 48271) % 2147483647
    local k = s % 64 + 1
    bytes[i] = ALPHABET:sub(k, k)
  end
  return table.concat(bytes)
end

local function checksum(text)
  local h = 0
  for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
  return h
end

local box
local function showBox(title, text, onMeasure)
  if not box then
    box = CreateFrame("Frame", "VaultProbeBox", UIParent, "BasicFrameTemplateWithInset")
    box:SetSize(620, 420)
    box:SetPoint("CENTER")
    box:SetFrameStrata("DIALOG")
    box:SetMovable(true)
    box:EnableMouse(true)
    box:RegisterForDrag("LeftButton")
    box:SetScript("OnDragStart", box.StartMoving)
    box:SetScript("OnDragStop", box.StopMovingOrSizing)
    box.title = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    box.title:SetPoint("TOP", 0, -5)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -30)
    scroll:SetPoint("BOTTOMRIGHT", -32, 40)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetMaxLetters(0)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal)
    edit:SetWidth(570)
    edit:SetScript("OnEscapePressed", function() box:Hide() end)
    scroll:SetScrollChild(edit)
    box.edit = edit
    local measure = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    measure:SetSize(160, 22)
    measure:SetPoint("BOTTOMRIGHT", -12, 10)
    measure:SetText("measure what's here")
    measure:SetScript("OnClick", function() if box.onMeasure then box.onMeasure(box.edit:GetText()) end end)
    box.hint = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    box.hint:SetPoint("BOTTOMLEFT", 14, 16)
  end
  box.title:SetText(title)
  box.hint:SetText(text == "" and "Paste here (Ctrl+V), then measure." or "Ctrl+A, Ctrl+C to copy. Esc closes.")
  box.onMeasure = onMeasure
  local started = debugprofilestop and debugprofilestop() or 0
  box.edit:SetText(text)
  local setMs = (debugprofilestop and debugprofilestop() or 0) - started
  box:Show()
  box.edit:SetFocus()
  box.edit:HighlightText()
  return { set = #text, held = #box.edit:GetText(), letters = box.edit:GetNumLetters(), setMs = setMs }
end

local function measureFn(kind, length)
  return function(text)
    local r = { at = now(), kind = kind, expected = length, chars = #text, checksum = checksum(text) }
    if length then r.matches = text == testString(length) end
    db.editbox = db.editbox or {}
    db.editbox[#db.editbox + 1] = r
    say("box holds %d chars, checksum %d%s", r.chars, r.checksum,
      r.matches == nil and "" or (r.matches and ", matches" or ", does NOT match"))
  end
end

---------------------------------------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------------------------------------

local HELP = {
  "api: list the guild bank, messaging and encoding APIs this client has",
  "snap <label>: read every tab, its log and the money log (bank open or not)",
  "watch on|off: snapshot when the bank opens; record the log each time it updates",
  "note <text>: a timestamped note, to line up with what you did in game",
  "edit <length>: a test string of that length in a copy box (see paste-check.html)",
  "pastein: an empty box to paste into, then measure",
  "export: the latest snapshot as an export string, in the copy box",
  "msg: send guild addon messages of 255 and 256 chars to see what's allowed",
  "big <kb>: keep a string that big in SavedVariables, to check after /reload",
  "status: what's recorded so far",
  "reset: forget everything recorded",
}

local commands = {}

function commands.api()
  local api = surveyApi()
  local found = 0
  for _ in pairs(api.found) do found = found + 1 end
  say("build %s (%s), interface %s", tostring(api.build[1]), tostring(api.build[2]), tostring(api.build[4]))
  say("%d present, %d missing: %s", found, #api.missing, table.concat(api.missing, ", "))
  say("MAX_GUILDBANK_TABS=%s, slots per tab=%s", tostring(MAX_GUILDBANK_TABS), tostring(MAX_GUILDBANK_SLOTS_PER_TAB))
end

function commands.snap(rest)
  snapshot(rest ~= "" and rest or "manual")
end

function commands.watch(rest)
  db.watch = rest ~= "off"
  say("watch %s", db.watch and "on" or "off")
end

function commands.note(rest)
  db.notes[#db.notes + 1] = { at = now(), text = rest, date = date("%Y-%m-%d %H:%M:%S") }
  say("noted at %s", date("%H:%M:%S"))
end

function commands.edit(rest)
  local length = tonumber(rest) or 10000
  local text = testString(length)
  local r = showBox(("test string: %d chars, checksum %d"):format(length, checksum(text)), text, measureFn("copyout", length))
  r.at, r.kind = now(), "set"
  db.editbox = db.editbox or {}
  db.editbox[#db.editbox + 1] = r
  say("asked for %d chars; the box holds %d (%d letters), SetText took %.0f ms", r.set, r.held, r.letters, r.setMs)
end

function commands.pastein()
  showBox("paste in", "", measureFn("pastein"))
end

function commands.export()
  local snap = db.snapshots[#db.snapshots]
  if not snap then say("take a snapshot first: /vprobe snap") return end
  local text, report = exportString(snap)
  local r = showBox(("export of '%s': %s, %d chars"):format(snap.label, report.method, #text), text, measureFn("export"))
  report.box = r
  say("JSON %d chars -> %s, %d chars in the box (%d held)", report.jsonChars, report.method, #text, r.held)
end

function commands.msg()
  local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
  if not send then say("C_ChatInfo.SendAddonMessage is missing") return end
  local results = {}
  for _, length in ipairs({ 255, 256 }) do
    local body = ("%d:"):format(length) .. string.rep("x", length - #("%d:"):format(length))
    results[#results + 1] = { length = length, at = now(), result = pack(pcall(send, PREFIX, body, "GUILD")) }
  end
  db.messages = db.messages or {}
  db.messages[#db.messages + 1] = results
  say("sent 255 and 256 chars to GUILD; echoes land in the event log")
end

function commands.big(rest)
  local kb = tonumber(rest) or 1024
  db.big = string.rep("0123456789abcdef", kb * 64)
  db.bigSetAt = now()
  say("kept %d KB; /reload, then /vprobe status", kb)
end

function commands.status()
  say("events %d, snapshots %d, captures %d, notes %d, watch %s, bank %s",
    #db.events, #db.snapshots, #db.captures, #db.notes, db.watch and "on" or "off", state.bankOpen and "open" or "closed")
  if db.bigCheck then say("big string after the last load: %d KB", db.bigCheck / 1024) end
  for e, ok in pairs(db.registered or {}) do
    if ok ~= true then say("could not register %s", e) end
  end
end

function commands.reset()
  VaultProbeDB = { version = 1, events = {}, snapshots = {}, captures = {}, notes = {}, registered = db.registered }
  db = VaultProbeDB
  say("reset")
end

function commands.help()
  for _, line in ipairs(HELP) do say("/vprobe %s", line) end
end

SLASH_VAULTPROBE1 = "/vprobe"
SlashCmdList.VAULTPROBE = function(input)
  if not db then return end
  local name, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
  local command = commands[(name or ""):lower()] or commands.help
  command(rest or "")
end
