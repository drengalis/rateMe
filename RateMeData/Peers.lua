-- Storage class implemented by RateMeData; bound into the RateMe interface for existing callers.
local _, Store = ...
local A = Store.API

-- Peer tiers, best first:
--   1 trusted  - on your friends list or in your guild (checked by RateMe
--                through the game's own lists, so strangers cannot fake it)
--   2 proven   - has sent a real rating reply or shared review to your lookup
--   3 newcomer - has only greeted you (or announced a rating)
-- A peer can only be pushed out of a list by someone in the same or a
-- better tier. Repeated greetings never move a newcomer up the list.
--
-- Peer lists: each peer records which lists it belongs to, by where it was
-- heard from (a player can be in several). Each list has its own limit, so a
-- busy city cannot push guildmates or group members out. Lookups still use
-- all peers together, in tier order.
--   guild  - guild hellos and guild announcements (no limit)
--   group  - party, raid and instance hellos and announcements
--   nearby - hellos yelled by players near you
--   other  - found by whisper: lookup replies, introductions, shared reviews
Store.PEER_LISTS = {"guild", "group", "nearby", "other"}
Store.PEER_LIST_LIMITS = {group = 500, nearby = 500, other = 500} -- guild: none
local LIST_LIMITS = Store.PEER_LIST_LIMITS
local NEW_PEERS_PER_MINUTE = 10 -- strangers admitted by greeting, per list

local CHANNEL_LISTS = {GUILD = "guild", PARTY = "group", RAID = "group",
    INSTANCE_CHAT = "group", YELL = "nearby", SAY = "nearby", UNKNOWN = "nearby"}
-- Which list a message's channel puts its sender in.
function A:PeerListForChannel(channel)
    return CHANNEL_LISTS[channel] or "other"
end

function A:PeerTier(key, peer)
    if self.IsTrustedPeerKey and self:IsTrustedPeerKey(key) then return 1 end
    if type(peer) == "table" and peer.proven then return 2 end
    return 3
end

-- Within a tier: trusted/proven peers by most recent activity, newcomers by
-- when they were first added (a greeting does not refresh that).
local function rankTime(peer, tier)
    if tier == 3 then return peer.added or peer.seen or 0 end
    return peer.proven and math.max(peer.proven, peer.seen or 0) or peer.seen or 0
end

-- Keep a list within its limit: drop the worst-tier, oldest-ranked member
-- from that list only. A peer left in no list is forgotten.
function A:TrimPeerList(list)
    local limit = LIST_LIMITS[list]
    if not limit then return end
    local count = 0
    for _, p in pairs(self.data.peers) do
        if type(p.lists) == "table" and p.lists[list] then count = count + 1 end
    end
    while count > limit do
        local victim, worstTier, worstTime
        for k, p in pairs(self.data.peers) do
            if type(p.lists) == "table" and p.lists[list] then
                local tier = self:PeerTier(k, p)
                local time = rankTime(p, tier)
                if not victim or tier > worstTier or (tier == worstTier and time < worstTime) then
                    victim, worstTier, worstTime = k, tier, time
                end
            end
        end
        if not victim then break end
        local item = self.data.peers[victim]
        item.lists[list] = nil
        if next(item.lists) == nil then self.data.peers[victim] = nil end
        count = count - 1
    end
end

-- kind: "greeting" (hello/ack or announcement: rate-limited for strangers,
-- never refreshes rank), "proven" (a real reply to our lookup), or nil
-- (plain add, used by tests and internal callers).
-- list: "guild", "group", "nearby" or "other" (default).
function A:RememberPeer(name, kind, list)
    local key = self:Key(name)
    if not key or key == self:Key(self.myName) then return end
    list = LIST_LIMITS[list] and list or (list == "guild" and "guild") or "other"
    local now = self:Stamp()
    local item = self.data.peers[key]
    local inList = item and type(item.lists) == "table" and item.lists[list]
    local admit = true
    if not inList and kind == "greeting" and self:PeerTier(key, item) == 3 then
        -- At most NEW_PEERS_PER_MINUTE strangers join each list per minute by greeting.
        self.peerAdmissions = self.peerAdmissions or {}
        local window = self.peerAdmissions[list]
        local t = self.Now and self:Now() or now
        if not window or t - window.started >= 60 then
            window = {started = t, count = 0}
            self.peerAdmissions[list] = window
        end
        if window.count >= NEW_PEERS_PER_MINUTE then
            admit = false
        else
            window.count = window.count + 1
        end
    end
    if not item and not admit then return end
    item = item or {added = now}
    if type(item.lists) ~= "table" then item.lists = {} end
    if admit then item.lists[list] = now end
    item.name = self:CleanName(name)
    item.seen = now -- last heard from at all: used only to tell who is online
    item.added = item.added or now
    if kind == "proven" then item.proven = now end
    self.data.peers[key] = item
    if admit and not inList then self:TrimPeerList(list) end
end

-- Number of peers in each list.
function A:PeerListCounts()
    local counts = {}
    for _, list in ipairs(Store.PEER_LISTS) do counts[list] = 0 end
    for _, p in pairs(self.data.peers) do
        if type(p.lists) == "table" then
            for list in pairs(p.lists) do
                if counts[list] then counts[list] = counts[list] + 1 end
            end
        end
    end
    return counts
end

-- Peers seen in the last hour, best tier first. Within a tier, trusted and
-- proven peers are ordered by recent activity, newcomers by first contact.
function A:RankedPeers(exclude)
    local ranked = {}
    local cutoff = self:Stamp() - 3600
    local excluded, mine = self:Key(exclude), self:Key(self.myName)
    for key, peer in pairs(self.data.peers) do
        if peer.seen and peer.seen >= cutoff and peer.name and key ~= excluded and key ~= mine then
            local tier = self:PeerTier(key, peer)
            ranked[#ranked + 1] = {name = peer.name, tier = tier, time = rankTime(peer, tier), key = key}
        end
    end
    table.sort(ranked, function(x, y)
        if x.tier ~= y.tier then return x.tier < y.tier end
        if x.tier == 3 then
            if x.time ~= y.time then return x.time < y.time end
        elseif x.time ~= y.time then return x.time > y.time end
        return x.key < y.key
    end)
    return ranked
end

function A:PeerNames(exclude, maximum)
    local result = {}
    for _, peer in ipairs(self:RankedPeers(exclude)) do
        if maximum and #result >= maximum then break end
        result[#result + 1] = peer.name
    end
    return result
end

function A:SetPeerHello(name, stamp)
    local key = self:Key(name)
    if key and type(self.data.peers[key]) == "table" then
        self.data.peers[key].hello = stamp
    end
end
