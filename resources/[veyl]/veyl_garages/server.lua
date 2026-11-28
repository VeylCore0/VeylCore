-- veyl_garages server: take out / park owned vehicles and release impounded ones. Ownership, reservation and
-- storage state are owned by veyl_vehicles; this resource checks location, prices the impound release and charges it.

local G = GaragesConfig
local S = G.Sharing

Veyl.Startup({ 'veyl_core', 'veyl_vehicles' }, function()
    return Veyl.Migrate({
        { id = '001_shares', sql = {
            [[CREATE TABLE IF NOT EXISTS veyl_garage_shares (
                owned_id INT UNSIGNED NOT NULL,
                owner_cid VARCHAR(16) NOT NULL,
                citizenid VARCHAR(16) NOT NULL,
                name VARCHAR(64) NOT NULL,
                owner_name VARCHAR(64) NOT NULL,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                PRIMARY KEY (owned_id, citizenid),
                KEY idx_member (citizenid),
                KEY idx_owner (owner_cid)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
        } },
    })
end)

local function vehicles(name, ...) return Veyl.Await('veyl_vehicles', name, 20000, ...) end
local function core(name, ...) return Veyl.Await('veyl_core', name, 15000, ...) end

local places, labels = {}, {}
for _, g in ipairs(GaragesConfig.Garages) do places[g.id] = g labels[g.id] = g.label end
places[GaragesConfig.Impound.id] = GaragesConfig.Impound
labels[GaragesConfig.Impound.id] = GaragesConfig.Impound.label

local function near(src, place, radius)
    local pc = Veyl.GetPlayerCoords(src)
    return pc ~= nil and #(pc - place.coords) <= radius
end

local function catalogName(model)
    local def = exports.veyl_core:GetVehicles()[model]
    return def and def.name or model, def and def.brand or nil
end

local function balancesOf(src)
    local pd = Veyl.GetPlayerData(src)
    return { cash = pd and pd.money.cash or 0, bank = pd and pd.money.bank or 0 }
end

local function charName(pd) return pd and ('%s %s'):format(pd.charinfo and pd.charinfo.firstname or '', pd.charinfo and pd.charinfo.lastname or ''):gsub('^%s+', ''):gsub('%s+$', '') or 'Unknown' end

--- Is this vehicle shared with that player?
local function isSharedWith(ownedId, citizenid)
    return S.Enabled and MySQL.scalar.await('SELECT 1 FROM veyl_garage_shares WHERE owned_id = ? AND citizenid = ?', { ownedId, citizenid }) ~= nil
end

--- The vehicle row for someone who may use it: their own, or one shared with them. Returns row, shared (bool), or nil + an error response.
local function accessTo(citizenid, ownedId)
    if not Veyl.Validate.int(ownedId, 1) then return nil, nil, Veyl.Err('INVALID_INPUT', 'Choose a vehicle') end
    local res = vehicles('GetOwnedVehicle', ownedId)
    if not (res and res.ok) then return nil, nil, Veyl.Err('NOT_FOUND', 'That is not your vehicle') end
    if res.data.citizenid == citizenid then return res.data, false end
    if isSharedWith(ownedId, citizenid) then return res.data, true end
    return nil, nil, Veyl.Err('NOT_FOUND', 'That is not your vehicle')
end

--- list(placeId) -> screen data for a garage or the impound lot.
Veyl.RegisterCallback('list', function(src, citizenid, placeId)
    local place = places[placeId]
    if not place then return Veyl.Err('NOT_FOUND', 'Unknown garage') end
    if not near(src, place, GaragesConfig.UseRadius + 4.0) then return Veyl.Err('TOO_FAR', 'Walk up to the garage') end
    local res = vehicles('GetOwnedVehicles', citizenid)
    if not res.ok then return res end
    local isImpound = placeId == GaragesConfig.Impound.id
    local list = {}
    local counts = {}
    if S.Enabled then
        for _, r in ipairs(MySQL.query.await('SELECT owned_id, COUNT(*) AS n FROM veyl_garage_shares WHERE owner_cid = ? GROUP BY owned_id', { citizenid }) or {}) do counts[r.owned_id] = r.n end
    end
    for _, v in ipairs(res.data) do
        local name, brand = catalogName(v.model)
        v.name, v.brand = v.label or name, brand
        v.garageLabel = v.garage and labels[v.garage] or nil
        v.here = (v.state == 'garaged' and v.garage == placeId) or (isImpound and v.state == 'impound')
        v.shareCount = counts[v.id] or 0
        list[#list + 1] = v
    end
    -- Vehicles other players shared with you. They can be taken out of a garage and parked again, but not released from the impound lot.
    if S.Enabled then
        for _, sh in ipairs(MySQL.query.await('SELECT owned_id, owner_name FROM veyl_garage_shares WHERE citizenid = ? ORDER BY owned_id', { citizenid }) or {}) do
            local r = vehicles('GetOwnedVehicle', sh.owned_id)
            if r and r.ok then
                local v = r.data
                local name, brand = catalogName(v.model)
                v.name, v.brand = v.label or name, brand
                v.garageLabel = v.garage and labels[v.garage] or nil
                v.here = v.state == 'garaged' and v.garage == placeId
                v.shared, v.ownerName, v.citizenid = true, sh.owner_name, nil
                list[#list + 1] = v
            end
        end
    end
    return Veyl.Ok({
        kind = isImpound and 'impound' or 'garage', placeId = placeId, title = place.label,
        vehicles = list, balances = balancesOf(src), methods = GaragesConfig.PaymentMethods,
    })
end, { cooldown = 750 })

--- takeOut({ placeId, ownedId, spawnIndex, method?, opId? })
Veyl.RegisterCallback('takeOut', function(src, citizenid, req)
    if type(req) ~= 'table' then return Veyl.Err('INVALID_INPUT', 'Invalid request') end
    local place = places[req.placeId]
    if not place then return Veyl.Err('NOT_FOUND', 'Unknown garage') end
    if not near(src, place, GaragesConfig.UseRadius + 4.0) then return Veyl.Err('TOO_FAR', 'Walk up to the garage') end
    local spawn = Veyl.Validate.int(req.spawnIndex, 1, #place.spawns) and place.spawns[req.spawnIndex]
    if not spawn then return Veyl.Err('BLOCKED', 'The parking spaces are blocked. Clear a space and try again.') end
    if not Veyl.Validate.int(req.ownedId, 1) then return Veyl.Err('INVALID_INPUT', 'Choose a vehicle') end

    local row, shared, denied = accessTo(citizenid, req.ownedId)
    if not row then return denied end
    local ownerCid = row.citizenid

    local isImpound = place.id == GaragesConfig.Impound.id
    if shared and isImpound then return Veyl.Err('NO_PERMISSION', 'Only the owner can release it from the impound lot') end
    if isImpound and row.state == 'impound' then
        if row.impoundFee > 0 then
            if not Veyl.Validate.oneOf(req.method, GaragesConfig.PaymentMethods) then return Veyl.Err('INVALID_INPUT', 'Choose cash or bank') end
            if not Veyl.Validate.str(req.opId, 8, 64, '^[%w%-]+$') then return Veyl.Err('INVALID_INPUT', 'Missing operation id') end
            local pay = core('DebitOnce', citizenid, req.method, row.impoundFee, ('Impound release %s'):format(row.plate),
                ('impound:%s:%s'):format(citizenid, req.opId))
            if not pay.ok and pay.code ~= 'DUPLICATE_OPERATION' then
                if pay.code == 'TIMEOUT' then return Veyl.Err('PENDING', 'Payment is being verified. Try again in a moment.') end
                return pay
            end
        end
        local res = vehicles('SpawnOwnedVehicle', src, citizenid, row.id, spawn, { from = 'impound', garage = place.id })
        if not res.ok then return res end
        Veyl.Audit(src, 'impound_release', { plate = row.plate, fee = row.impoundFee })
        return Veyl.Ok({ plate = res.data.plate, balances = balancesOf(src) },
            row.impoundFee > 0 and ('Released for $%d'):format(row.impoundFee) or 'Vehicle released')
    end

    local res = vehicles('SpawnOwnedVehicle', src, ownerCid, row.id, spawn, { from = 'garaged', garage = place.id })
    if not res.ok then return res end
    if shared then
        -- The vehicle is registered to its owner; the borrower gets the keys for as long as it is out.
        pcall(function() exports.veyl_vehiclekeys:GiveKey(res.data.vehicleId, citizenid) end)
        Veyl.Audit(src, 'shared_vehicle_out', { ownedId = row.id, owner = ownerCid })
    end
    return Veyl.Ok({ plate = res.data.plate }, ('%s is ready'):format(row.label or catalogName(row.model)))
end, { cooldown = 1500 })

--- park(placeId, netId, props): only the owner, near a garage, with the vehicle empty.
Veyl.RegisterCallback('park', function(src, citizenid, placeId, netId, props)
    local place = places[placeId]
    if not place or place.id == GaragesConfig.Impound.id then return Veyl.Err('NOT_FOUND', 'Unknown garage') end
    if not near(src, place, GaragesConfig.ParkRadius + 5.0) then return Veyl.Err('TOO_FAR', 'Drive closer to the garage') end
    local entity = Veyl.Validate.int(netId, 1) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or #(GetEntityCoords(entity) - place.coords) > GaragesConfig.ParkRadius + 5.0 then
        return Veyl.Err('TOO_FAR', 'Bring the vehicle closer to the garage')
    end
    local pc = Veyl.GetPlayerCoords(src)
    if not pc or #(pc - GetEntityCoords(entity)) > 6.0 then return Veyl.Err('TOO_FAR', 'Stand next to the vehicle') end
    -- A vehicle shared with you is parked on behalf of its owner.
    local actAs = citizenid
    local ownedId = exports.veyl_vehicles:GetOwnedVehicleIdFromEntity(entity)
    if ownedId then
        local acc = vehicles('GetOwnedVehicle', ownedId)
        if acc and acc.ok and acc.data.citizenid ~= citizenid and isSharedWith(ownedId, citizenid) then actAs = acc.data.citizenid end
    end
    local res = vehicles('StoreOwnedVehicle', src, actAs, netId, place.id, props)
    if not res.ok then return res end
    return Veyl.Ok(nil, ('Parked at %s'):format(place.label))
end, { cooldown = 1500 })

---------------------------------------------------------------------------
-- Sharing a vehicle
---------------------------------------------------------------------------
local function ownedBy(citizenid, ownedId)
    if not Veyl.Validate.int(ownedId, 1) then return nil end
    local res = vehicles('GetOwnedVehicle', ownedId)
    if res and res.ok and res.data.citizenid == citizenid then return res.data end
end

local function members(ownedId)
    local out = {}
    for _, r in ipairs(MySQL.query.await('SELECT citizenid, name FROM veyl_garage_shares WHERE owned_id = ? ORDER BY created_at', { ownedId }) or {}) do out[#out + 1] = { citizenid = r.citizenid, name = r.name } end
    return out
end

--- shares(ownedId): who can use it, and who is standing near enough to be added.
Veyl.RegisterCallback('shares', function(src, citizenid, ownedId)
    if not S.Enabled then return Veyl.Err('UNAVAILABLE', 'Sharing is switched off') end
    if not ownedBy(citizenid, ownedId) then return Veyl.Err('NOT_FOUND', 'That is not your vehicle') end
    local pc = Veyl.GetPlayerCoords(src)
    local have = {}
    local list = members(ownedId)
    for _, m in ipairs(list) do have[m.citizenid] = true end
    local nearby = {}
    for _, s in ipairs(GetPlayers()) do
        local id = tonumber(s)
        local cid = id ~= src and Veyl.GetCitizenId(id)
        local at = cid and Veyl.GetPlayerCoords(id)
        if cid and not have[cid] and pc and at and #(pc - at) <= S.NearDistance then nearby[#nearby + 1] = { id = id, name = charName(Veyl.GetPlayerData(id)) } end
    end
    return Veyl.Ok({ members = list, nearby = nearby, max = S.MaxMembers })
end, { cooldown = 500 })

--- shareAdd(ownedId, playerId): the owner lets a player standing next to them use the vehicle.
Veyl.RegisterCallback('shareAdd', function(src, citizenid, ownedId, target)
    if not S.Enabled then return Veyl.Err('UNAVAILABLE', 'Sharing is switched off') end
    if not ownedBy(citizenid, ownedId) then return Veyl.Err('NOT_FOUND', 'That is not your vehicle') end
    target = Veyl.Validate.int(target, 1) and target or nil
    local tcid = target and target ~= src and Veyl.GetCitizenId(target)
    local pc, tc = Veyl.GetPlayerCoords(src), target and Veyl.GetPlayerCoords(target)
    if not tcid or not pc or not tc or #(pc - tc) > S.NearDistance then return Veyl.Err('NOT_FOUND', 'That player has to be standing next to you') end
    local n = MySQL.scalar.await('SELECT COUNT(*) FROM veyl_garage_shares WHERE owned_id = ?', { ownedId }) or 0
    if n >= S.MaxMembers then return Veyl.Err('LIMIT', ('A vehicle can be shared with %d people'):format(S.MaxMembers)) end
    local name, owner = charName(Veyl.GetPlayerData(target)), charName(Veyl.GetPlayerData(src))
    MySQL.query.await('INSERT IGNORE INTO veyl_garage_shares (owned_id, owner_cid, citizenid, name, owner_name) VALUES (?, ?, ?, ?, ?)', { ownedId, citizenid, tcid, name, owner })
    Veyl.Audit(src, 'vehicle_share', { ownedId = ownedId, with = tcid })
    Veyl.Notify(target, ('%s shared a vehicle with you. Take it out of any garage.'):format(owner), 'success', 7000)
    return Veyl.Ok({ members = members(ownedId) }, ('Shared with %s'):format(name))
end, { cooldown = 800 })

--- shareRemove(ownedId, citizenid): the owner takes the access back.
Veyl.RegisterCallback('shareRemove', function(src, citizenid, ownedId, memberCid)
    if not ownedBy(citizenid, ownedId) then return Veyl.Err('NOT_FOUND', 'That is not your vehicle') end
    if not Veyl.Validate.str(memberCid, 1, 16) then return Veyl.Err('INVALID_INPUT', 'Invalid player') end
    local n = MySQL.update.await('DELETE FROM veyl_garage_shares WHERE owned_id = ? AND citizenid = ? AND owner_cid = ?', { ownedId, memberCid, citizenid })
    if n < 1 then return Veyl.Err('NOT_FOUND', 'They did not have access') end
    Veyl.Audit(src, 'vehicle_unshare', { ownedId = ownedId, from = memberCid })
    return Veyl.Ok({ members = members(ownedId) }, 'Access removed')
end, { cooldown = 600 })

--- shareLeave(ownedId): someone a vehicle was shared with gives the access up.
Veyl.RegisterCallback('shareLeave', function(src, citizenid, ownedId)
    if not Veyl.Validate.int(ownedId, 1) then return Veyl.Err('INVALID_INPUT', 'Choose a vehicle') end
    local n = MySQL.update.await('DELETE FROM veyl_garage_shares WHERE owned_id = ? AND citizenid = ?', { ownedId, citizenid })
    if n < 1 then return Veyl.Err('NOT_FOUND', 'That vehicle was not shared with you') end
    return Veyl.Ok(nil, 'You gave up access to that vehicle')
end, { cooldown = 600 })

--- IsSharedWith(ownedId, citizenid) -> bool, for other resources.
exports('IsSharedWith', function(ownedId, citizenid) return isSharedWith(tonumber(ownedId) or 0, tostring(citizenid)) end)

--- GetPlaces() -> { { id, label, kind = 'garage'|'impound', x, y, z } } (used by the phone's Garage app for waypoints).
exports('GetPlaces', function()
    local out = {}
    for _, g in ipairs(GaragesConfig.Garages) do out[#out + 1] = { id = g.id, label = g.label, kind = 'garage', x = g.coords.x, y = g.coords.y, z = g.coords.z } end
    local i = GaragesConfig.Impound
    out[#out + 1] = { id = i.id, label = i.label, kind = 'impound', x = i.coords.x, y = i.coords.y, z = i.coords.z }
    return out
end)
