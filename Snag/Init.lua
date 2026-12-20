-- Starts Snag at its own ADDON_LOADED: addons that list Snag in OptionalDeps load after it, so
-- errors raised while they load are caught too. The only file that touches WoW globals at load.
local ADDON, ns = ...

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage(ns.Snag.TAG .. " " .. msg)
end

-- What addons call. Every call is guarded and does nothing if Snag failed to start; a caught error goes to the reporter.
local function defineAPI()
  SnagAPI = {
    API = 1,
    ReportProblem = function(folder)
      if not ns.reporter then return end
      local ok, err = pcall(ns.reporter.openReport, ns.reporter, folder)
      if not ok and ns.reporter then ns.reporter:fail(err) end
    end,
    SetContext = function(folder, fn)
      if not ns.reporter then return end
      local ok, err = pcall(ns.reporter.SetContext, ns.reporter, folder, fn)
      if not ok and ns.reporter then ns.reporter:fail(err) end
    end,
  }
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
  if event == "ADDON_LOADED" then
    if name ~= ADDON then return end
    self:UnregisterEvent("ADDON_LOADED")
    defineAPI()
    local ok, err = pcall(function()
      if type(SnagDB) ~= "table" then SnagDB = {} end
      if SnagDB.dev == nil then SnagDB.dev = false end
      if SnagDB.quiet == nil then SnagDB.quiet = false end
      if type(SnagDB.recent) ~= "table" then SnagDB.recent = {} end
      ns.reporter = ns.Snag.Start({ state = function() return SnagDB end })
      SLASH_SNAG1 = "/snag"
      -- Not guarded: /snag crash raises its test error here on purpose.
      SlashCmdList.SNAG = function(msg) ns.reporter:HandleSlash(msg, say) end
      self:RegisterEvent("PLAYER_LOGIN")
    end)
    if not ok then pcall(say, "couldn't start: " .. tostring(err)) end
  elseif event == "PLAYER_LOGIN" then
    self:UnregisterEvent("PLAYER_LOGIN")
    -- Metadata is readable before an addon loads; this second read only catches late changes, and
    -- lines held back until login print now.
    if ns.reporter then ns.reporter:OnLogin() end
  end
end)
