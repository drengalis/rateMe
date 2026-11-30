-- Rating-based visual highlights for friendly players.
-- In the open world: glow around customizable, visible friendly nameplates.
-- In parties/raids: glow around supported Blizzard unit frames.
-- Never attempt to modify forbidden nameplates or protected frames in combat.
local _, A = ...
-- Battleground pause (see A:PausedInBattleground in Core.lua); false when unavailable.
local function pausedInBattleground()
    return A.PausedInBattleground ~= nil and A:PausedInBattleground() or false
end

local GOLD = {1.00, 0.72, 0.18}
local RED  = {1.00, 0.19, 0.22}
local SCAN_INTERVAL = 2

function A:HighlightColor(guid)
    if not self.db or not self.db.settings.ratingHighlights
        or not self.db.settings.ratingHighlightsGlow then return nil end
    local settings = self.db.settings
    local personal = settings.ratingHighlightsPersonal and self:GetPersonalScore(guid) or nil
    -- Own rating joins the community score only when both sources are chosen.
    local community = settings.ratingHighlightsCommunity
        and self:GetFreshCommunityScore(guid, settings.ratingHighlightsPersonal) or nil
    -- With both sources enabled, red takes precedence over gold. A neutral
    -- personal score must not conceal a low community score, or vice versa.
    if (personal and personal < 2) or (community and community < 2) then return RED end
    if (personal and personal >= 4) or (community and community >= 4) then return GOLD end
    return nil
end

-- The nameplate badge is distinct from glow: always one star showing one
-- numeric score. A fresh community sample has priority when both sources are
-- selected; the owner's score is a local fallback, never a stale peer sample.
function A:NameplateBadgeScore(guid)
    local settings = self.db and self.db.settings
    if not settings or not settings.ratingHighlights or not settings.ratingHighlightsBadge then return nil end
    return self:IndicatorScore(guid)
end

-- One score for every star indicator (nameplate, chat): a fresh
-- community sample first, then the player's own rating, per the source options.
function A:IndicatorScore(guid)
    local settings = self.db and self.db.settings
    if not settings or not settings.ratingHighlights or type(guid) ~= "string" then return nil end
    if settings.ratingHighlightsCommunity then
        local score = self:GetFreshCommunityScore(guid, settings.ratingHighlightsPersonal)
        if type(score) == "number" and score >= 1 and score <= 5 then return score, "community" end
    end
    if settings.ratingHighlightsPersonal then
        local score = self:GetPersonalScore(guid)
        if type(score) == "number" and score >= 1 and score <= 5 then return score, "personal" end
    end
    return nil
end

function A:WantsCommunityIndicators()
    local s = self.db and self.db.settings
    return s and s.ratingHighlights and (s.ratingHighlightsGlow or s.ratingHighlightsBadge)
        and s.ratingHighlightsCommunity
end

local function badgeColor(score)
    if score < 2 then return RED end
    if score >= 4 then return GOLD end
    return {0.72, 0.78, 0.88}
end

local function usable(frame)
    if not frame then return false end
    local ok, allowed = pcall(function()
        return not frame.IsForbidden or not frame:IsForbidden()
    end)
    return ok and allowed
end

-- Highlights stay off in dungeons and raids, and in battlegrounds when the
-- player has turned automatic features off there.
local function isPvEInstance()
    if pausedInBattleground() then return true end
    if not IsInInstance then return false end
    local ok, inside, kind = pcall(IsInInstance)
    return ok and inside and (kind == "party" or kind == "raid")
end

-- An actual diffuse glow, not a rectangular coloured border. The three
-- bundled white textures contain smooth alpha gradients and are tinted here.
-- Each is 32-bit TGA so no external addon or font glyph is required.
local GLOW_MEDIA = "Interface\\AddOns\\RateMe\\Media\\"
local GLOW_SPREAD = 36

local function glowTexture(overlay, path)
    local texture = overlay:CreateTexture(nil, "OVERLAY")
    texture:SetTexture(GLOW_MEDIA .. path)
    texture:SetBlendMode("ADD")
    return texture
end

-- Nameplate additions share the layer of the visible nameplate part they
-- are attached to (in-game: health bar/UnitFrame in MEDIUM strata, level 2;
-- the plate container itself sits in WORLD at 100+). Drawing just above that
-- keeps them on the nameplate, but under bags, the map and other windows,
-- instead of on top of everything as the old HIGH strata did.
local function matchNameplateLayer(frame, anchor, offset)
    local ok, strata, level = pcall(function()
        return anchor:GetFrameStrata(), anchor:GetFrameLevel()
    end)
    if not ok or type(strata) ~= "string" then strata = "MEDIUM" end
    if not ok or type(level) ~= "number" then level = 1 end
    if frame:GetFrameStrata() ~= strata then frame:SetFrameStrata(strata) end
    if frame:GetFrameLevel() ~= level + offset then frame:SetFrameLevel(level + offset) end
end
A.MatchNameplateLayer = matchNameplateLayer

local function makeGlow(anchor, nameplate)
    -- The overlay is deliberately not parented to a protected Blizzard frame.
    -- Its points track the visible health bar (where available) without
    -- changing the nameplate's dimensions or its native health-bar colours.
    local overlay = CreateFrame("Frame", nil, UIParent)
    overlay:EnableMouse(false)
    overlay:SetAllPoints(anchor)
    if nameplate then
        matchNameplateLayer(overlay, anchor, 1)
    else
        local ok, strata = pcall(function() return anchor:GetFrameStrata() end)
        overlay:SetFrameStrata(ok and strata or "MEDIUM")
        local okLevel, level = pcall(function() return anchor:GetFrameLevel() end)
        overlay:SetFrameLevel((okLevel and type(level) == "number" and level or 1) + 4)
    end
    overlay.glowTextures = {}
    local function add(path, point, relativePoint, width, height, secondary, secondaryPoint)
        local tex = glowTexture(overlay, path)
        if width then tex:SetWidth(width) end
        if height then tex:SetHeight(height) end
        tex:SetPoint(point, overlay, relativePoint, 0, 0)
        if secondary then tex:SetPoint(secondary, overlay, secondaryPoint, 0, 0) end
        overlay.glowTextures[#overlay.glowTextures + 1] = tex
    end
    -- Two horizontal gradients and two vertical gradients. No solid
    -- SetColorTexture borders: all four sides fade smoothly into the world.
    add("GlowHorizontal.tga", "LEFT", "TOPLEFT", nil, GLOW_SPREAD, "RIGHT", "TOPRIGHT")
    add("GlowHorizontal.tga", "LEFT", "BOTTOMLEFT", nil, GLOW_SPREAD, "RIGHT", "BOTTOMRIGHT")
    add("GlowVertical.tga", "TOP", "TOPLEFT", GLOW_SPREAD, nil, "BOTTOM", "BOTTOMLEFT")
    add("GlowVertical.tga", "TOP", "TOPRIGHT", GLOW_SPREAD, nil, "BOTTOM", "BOTTOMRIGHT")
    -- Soft radial corners smooth the transition between the four edges.
    for _, point in ipairs({"TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT"}) do
        local tex = glowTexture(overlay, "GlowCorner.tga")
        tex:SetSize(GLOW_SPREAD, GLOW_SPREAD)
        tex:SetPoint("CENTER", overlay, point, 0, 0)
        overlay.glowTextures[#overlay.glowTextures + 1] = tex
    end
    function overlay:SetRatingColor(color)
        for _, texture in ipairs(self.glowTextures) do
            texture:SetVertexColor(color[1], color[2], color[3], 0.85)
        end
        self:Show()
    end
    overlay:Hide()
    return overlay
end

-- Parent to UIParent, not Blizzard's protected nameplate frames. All anchors
-- are changed only out of combat; texture/text visibility is safe to refresh.
local function makeBadge(anchor)
    local badge = CreateFrame("Frame", nil, UIParent)
    badge:SetSize(46, 46)
    badge:EnableMouse(false)
    matchNameplateLayer(badge, anchor, 2)
    badge:SetPoint("RIGHT", anchor, "LEFT", -5, 0)
    local star = badge:CreateTexture(nil, "ARTWORK")
    star:SetTexture("Interface\\AddOns\\RateMe\\Media\\StarFull.tga")
    star:SetSize(46, 46)
    star:SetPoint("CENTER", badge, "CENTER", 0, 0)
    local value = badge:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    value:SetPoint("CENTER", badge, "CENTER", 0, -1)
    value:SetJustifyH("CENTER")
    value:SetWidth(40)
    if value.SetFont then
        value:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
    end
    value:SetTextColor(1, 1, 1, 1)
    if value.SetShadowColor then value:SetShadowColor(0, 0, 0, 1) end
    if value.SetShadowOffset then value:SetShadowOffset(1, -1) end
    function badge:SetRating(score)
        local tint = badgeColor(score)
        star:SetVertexColor(tint[1], tint[2], tint[3], 1)
        value:SetText(string.format("%.1f", math.floor(score * 10 + 0.5) / 10))
        self:Show()
    end
    badge:Hide()
    return badge
end

-- Limit the aura to the actual nameplate health bar when WoW exposes it.
-- The previous effect outlined the whole UnitFrame and looked like a box.
local function visibleBar(frame)
    if not usable(frame) then return false end
    local ok, visible = pcall(function()
        if frame.IsVisible and not frame:IsVisible() then return false end
        if frame.GetWidth and frame:GetWidth() <= 5 then return false end
        if frame.GetHeight and frame:GetHeight() <= 2 then return false end
        return true
    end)
    return ok and visible
end

local function nameplateGlowAnchor(plate)
    local unitFrame = plate and plate.UnitFrame
    if not usable(unitFrame) then return plate end
    -- Check these separately; a Lua sequence cannot contain nil slots when
    -- iterating with ipairs (the first missing property would stop the scan).
    if visibleBar(unitFrame.healthBar) then return unitFrame.healthBar end
    if visibleBar(unitFrame.HealthBar) then return unitFrame.HealthBar end
    local bars = unitFrame.HealthBarsContainer
    if usable(bars) then
        if visibleBar(bars.healthBar) then return bars.healthBar end
        if visibleBar(bars.HealthBar) then return bars.HealthBar end
    end
    return unitFrame
end

-- Background lookups for nameplates (priority 2) go through the shared
-- lookup queue in RateMeCommunication.
function A:QueuePassiveHighlightLookup(target, priority)
    if not self:WantsCommunityIndicators() or isPvEInstance() then return end
    if not self:ValidateStoredTarget(target) then return end
    local current = self:GetSummary(target.guid)
    if current and current.fresh then return end
    self:RequestLookup(target, priority or 2)
end

function A:OnNameplateAdded(unit)
    if not self.db.settings.ratingHighlights or isPvEInstance() then return end
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then return end
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    if not ok or not usable(plate) then return end
    local target = self:CaptureUnit(unit)
    if not target then return end
    local entry = self.nameplateHighlights[plate]
    if not entry then
        if InCombatLockdown and InCombatLockdown() then return end
        -- Prefer the visible health bar instead of outlining the entire
        -- nameplate (which produces an oversized rectangular selection box).
        local anchor = nameplateGlowAnchor(plate)
        if not usable(anchor) then return end
        local okGlow, overlay = pcall(makeGlow, anchor, true)
        if not okGlow or not overlay then
            self:Debug("Could not display a nameplate highlight for this player.")
            return
        end
        entry = {overlay = overlay, anchor = anchor}
        self.nameplateHighlights[plate] = entry
    elseif not (InCombatLockdown and InCombatLockdown()) then
        local anchor = nameplateGlowAnchor(plate)
        if usable(anchor) and anchor ~= entry.anchor then
            local okAnchor = pcall(function()
                entry.overlay:ClearAllPoints()
                entry.overlay:SetAllPoints(anchor)
            end)
            if okAnchor then entry.anchor = anchor end
        end
    end
    entry.unit, entry.guid = unit, target.guid
    if entry.anchor then pcall(matchNameplateLayer, entry.overlay, entry.anchor, 1) end
    local color = self:HighlightColor(target.guid)
    if color then entry.overlay:SetRatingColor(color) else entry.overlay:Hide() end
    if self.db.settings.ratingHighlightsBadge and not entry.badge
        and not (InCombatLockdown and InCombatLockdown()) then
        local okBadge, badge = pcall(makeBadge, entry.anchor)
        if okBadge then entry.badge, entry.badgeAnchor = badge, entry.anchor end
    end
    if entry.badge then
        if entry.anchor then pcall(matchNameplateLayer, entry.badge, entry.anchor, 2) end
        local score = self:NameplateBadgeScore(target.guid)
        if score then entry.badge:SetRating(score) else entry.badge:Hide() end
    end
    local summary = self:GetSummary(target.guid)
    if self:WantsCommunityIndicators() and (not summary or not summary.fresh) then
        self:QueuePassiveHighlightLookup(target)
    end
end

function A:OnNameplateRemoved(unit)
    for _, entry in pairs(self.nameplateHighlights) do
        if entry.unit == unit then
            entry.unit, entry.guid = nil, nil
            entry.overlay:Hide()
            if entry.badge then entry.badge:Hide() end
        end
    end
end

local function frameUnit(frame)
    if not usable(frame) then return nil end
    local ok, unit = pcall(function()
        if frame.GetUnit then
            local value = frame:GetUnit()
            if type(value) == "string" then return value end
        end
        if type(frame.unit) == "string" then return frame.unit end
        if type(frame.unitToken) == "string" then return frame.unitToken end
        if frame.GetAttribute then return frame:GetAttribute("unit") end
        return nil
    end)
    if ok and type(unit) == "string" then return unit end
    return nil
end

local function collectBlizzardGroupFrames()
    local frames = {}
    local function insert(frame)
        if usable(frame) and frame.IsShown and frame:IsShown() then
            frames[frame] = true
        end
    end
    -- Retail-derived party layout (also found in newer Classic/Forever clients).
    local party = _G.PartyFrame
    if usable(party) and party.PartyMemberFramePool and party.PartyMemberFramePool.EnumerateActive then
        pcall(function()
            for frame in party.PartyMemberFramePool:EnumerateActive() do insert(frame) end
        end)
    end
    for i = 1, 5 do
        insert(_G["CompactPartyFrameMember" .. i])
        insert(_G["PartyMemberFrame" .. i])
    end
    -- Blizzard's compact raid and raid-style party frames, if present.
    for i = 1, 40 do insert(_G["CompactRaidFrame" .. i]) end
    for g = 1, 8 do
        for m = 1, 5 do insert(_G["CompactRaidGroup" .. g .. "Member" .. m]) end
    end
    return frames
end

function A:RefreshHighlights()
    if not self.nameplateHighlights then return end
    local enabled = self.db.settings.ratingHighlights
    -- Do not touch secure frame geometry/anchors during combat. Existing glows
    -- can change colors; new party/raid overlays are installed out of combat.
    for plate, entry in pairs(self.nameplateHighlights) do
        if not enabled or isPvEInstance() or not usable(plate) or not entry.unit then
            entry.overlay:Hide()
            if entry.badge then entry.badge:Hide() end
        else
            local current = self:CaptureUnit(entry.unit)
            if not current or current.guid ~= entry.guid then
                entry.overlay:Hide()
                if entry.badge then entry.badge:Hide() end
                entry.guid, entry.unit = nil, nil
            else
                -- Blizzard sometimes lays out the health bar after the unit-
                -- added event. Move the unprotected overlay onto it when ready.
                if not (InCombatLockdown and InCombatLockdown()) then
                    local anchor = nameplateGlowAnchor(plate)
                    if usable(anchor) and anchor ~= entry.anchor then
                        local okAnchor = pcall(function()
                            entry.overlay:ClearAllPoints()
                            entry.overlay:SetAllPoints(anchor)
                        end)
                        if okAnchor then entry.anchor = anchor end
                    end
                    if self.db.settings.ratingHighlightsBadge and not entry.badge then
                        local okBadge, badge = pcall(makeBadge, entry.anchor)
                        if okBadge then entry.badge, entry.badgeAnchor = badge, entry.anchor end
                    end
                    if entry.badge and entry.badgeAnchor ~= entry.anchor then
                        local okBadgeAnchor = pcall(function()
                            entry.badge:ClearAllPoints()
                            entry.badge:SetPoint("RIGHT", entry.anchor, "LEFT", -5, 0)
                        end)
                        if okBadgeAnchor then entry.badgeAnchor = entry.anchor end
                    end
                end
                -- Blizzard can re-layer a recycled nameplate; follow it.
                if entry.anchor then
                    pcall(matchNameplateLayer, entry.overlay, entry.anchor, 1)
                    if entry.badge then pcall(matchNameplateLayer, entry.badge, entry.anchor, 2) end
                end
                local color = self:HighlightColor(entry.guid)
                if color then entry.overlay:SetRatingColor(color) else entry.overlay:Hide() end
                if entry.badge then
                    local score = self:NameplateBadgeScore(entry.guid)
                    if score then entry.badge:SetRating(score) else entry.badge:Hide() end
                end
            end
        end
    end
    if not enabled or not self.db.settings.ratingHighlightsGlow then
        for _, entry in pairs(self.groupFrameHighlights) do entry.overlay:Hide() end
        return
    end
    if InCombatLockdown and InCombatLockdown() then return end
    local frames = collectBlizzardGroupFrames()
    for frame in pairs(frames) do
        local unit = frameUnit(frame)
        local target = unit and self:CaptureUnit(unit)
        local entry = self.groupFrameHighlights[frame]
        if target then
            if not entry then
                entry = {overlay = makeGlow(frame, false)}
                self.groupFrameHighlights[frame] = entry
            end
            local color = self:HighlightColor(target.guid)
            if color then entry.overlay:SetRatingColor(color) else entry.overlay:Hide() end
        elseif entry then
            entry.overlay:Hide()
        end
    end
    for frame, entry in pairs(self.groupFrameHighlights) do
        if not frames[frame] then entry.overlay:Hide() end
    end
end

function A:OnHighlightSettingsChanged()
    self:RefreshHighlights()
    if self.db.settings.ratingHighlights and C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in ipairs(plates) do
                if plate then
                    local unit = plate.namePlateUnitToken or plate.unit or
                        (plate.UnitFrame and plate.UnitFrame.unit)
                    if type(unit) == "string" then self:OnNameplateAdded(unit) end
                end
            end
        end
    end
end

-- Chat: a coloured star and score in front of the message of a rated player,
-- e.g. "[Name]: <star>4.2 · hello". Names and their links are left untouched.
local CHAT_STAR_EVENTS = {
    "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER", "CHAT_MSG_PARTY",
    "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
    "CHAT_MSG_RAID_WARNING", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER",
    "CHAT_MSG_CHANNEL", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
}

local function chatStar(score)
    local tint = badgeColor(score)
    local r, g, b = math.floor(tint[1] * 255), math.floor(tint[2] * 255), math.floor(tint[3] * 255)
    return string.format("|TInterface\\AddOns\\RateMe\\Media\\StarFull.tga:0:0:0:0:64:64:0:64:0:64:%d:%d:%d|t|cff%02x%02x%02x%.1f|r \194\183 ",
        r, g, b, r, g, b, math.floor(score * 10 + 0.5) / 10)
end

local function chatFilter(_, _, message, ...)
    if type(message) ~= "string" then return false end
    local settings = A.db and A.db.settings
    if not settings or not settings.ratingHighlightsChat or pausedInBattleground() then return false end
    local guid = select(11, ...)
    if type(guid) ~= "string" or guid == A.myGuid then return false end
    local ok, score = pcall(A.IndicatorScore, A, guid)
    if not ok or not score then return false end
    return false, chatStar(score) .. message, ...
end

function A:InitializeChatStars()
    if self.chatStarsInstalled or not ChatFrame_AddMessageEventFilter then return end
    for _, event in ipairs(CHAT_STAR_EVENTS) do
        ChatFrame_AddMessageEventFilter(event, chatFilter)
    end
    self.chatStarsInstalled = true
end

function A:InitializeHighlights()
    self.nameplateHighlights = {}
    self.groupFrameHighlights = {}
    local events = CreateFrame("Frame")
    events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
    events:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
    events:RegisterEvent("GROUP_ROSTER_UPDATE")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:RegisterEvent("PLAYER_ENTERING_WORLD")
    events:SetScript("OnEvent", function(_, event, unit)
        if event == "NAME_PLATE_UNIT_ADDED" then
            A:OnNameplateAdded(unit)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            A:OnNameplateRemoved(unit)
        elseif event == "PLAYER_REGEN_ENABLED" then
            A:OnHighlightSettingsChanged()
        elseif event == "PLAYER_ENTERING_WORLD" then
            -- Hide all old plate overlays across instance/zone transitions.
            for _, entry in pairs(A.nameplateHighlights) do
                entry.overlay:Hide()
                if entry.badge then entry.badge:Hide() end
                entry.guid = nil; entry.unit = nil
            end
            A:RefreshHighlights()
        else
            A:RefreshHighlights()
        end
    end)
    self.highlightEvents = events
    self:InitializeChatStars()
    C_Timer.NewTicker(SCAN_INTERVAL, function() A:RefreshHighlights() end)
    C_Timer.After(1, function() A:OnHighlightSettingsChanged() end)
end
