-- veyl_dealership client: salesperson, blip, the catalog screen and the test drive. Prices shown are a preview; the server charges.

local screen = vlib.createScreen({ name = 'dealer' })

local function openDealer()
    if screen:isOpen() or not Veyl.IsLoaded() then return end
    local res = Veyl.Callback('veyl_dealership', 'catalog')
    if not res.ok then return Veyl.NotifyResult(res) end
    local ok, reason = screen:open('dealer:open', res.data)
    if not ok then Veyl.Notify(reason == 'busy' and 'Close the open menu first.' or 'Dealership UI unavailable.', 'warning') end
end

local function reply(cb, res) cb({ ok = res.ok, code = res.code, message = res.message, data = res.data }) end

RegisterNUICallback('purchase', function(data, cb)
    if not screen:isOpen() or type(data) ~= 'table' then return cb({ ok = false, code = 'INVALID_INPUT' }) end
    local d = DealershipConfig.Delivery
    local clear = not IsPositionOccupied(d.x, d.y, d.z, 3.0, false, true, true, false, false, 0, false)
    local fin = type(data.finance) == 'table' and { down = tonumber(data.finance.down), terms = tonumber(data.finance.terms) } or nil
    local res = Veyl.CallbackTimeout('veyl_dealership', 'purchase', 30000, {
        model = tostring(data.model or ''), method = data.method == 'bank' and 'bank' or 'cash',
        opId = tostring(data.opId or ''), expectedPrice = tonumber(data.expectedPrice), expectedDue = tonumber(data.expectedDue),
        deliver = clear, tradeIn = tonumber(data.tradeIn), finance = fin,
    })
    reply(cb, res)
    if res.ok then
        screen:close('purchased')
        Veyl.Notify(res.message, 'success', 9000)
        if res.data and res.data.delivered then SetNewWaypoint(d.x, d.y) end
    end
end)

RegisterNUICallback('quote', function(data, cb)
    if not screen:isOpen() or type(data) ~= 'table' then return cb({ ok = false, code = 'INVALID_INPUT' }) end
    local fin = type(data.finance) == 'table' and { down = tonumber(data.finance.down), terms = tonumber(data.finance.terms) } or nil
    CreateThread(function()
        reply(cb, Veyl.CallbackTimeout('veyl_dealership', 'quote', 15000, { model = tostring(data.model or ''), tradeIn = tonumber(data.tradeIn), finance = fin }))
    end)
end)

RegisterNUICallback('loans', function(_, cb)
    if not screen:isOpen() then return cb({ ok = false, code = 'INVALID_INPUT' }) end
    CreateThread(function() reply(cb, Veyl.CallbackTimeout('veyl_dealership', 'loans', 15000)) end)
end)

RegisterNUICallback('loanPay', function(data, cb)
    if not screen:isOpen() or type(data) ~= 'table' then return cb({ ok = false, code = 'INVALID_INPUT' }) end
    CreateThread(function()
        reply(cb, Veyl.CallbackTimeout('veyl_dealership', 'loanPay', 20000, {
            id = tonumber(data.id), amount = data.amount == 'all' and 'all' or tonumber(data.amount),
            method = data.method == 'cash' and 'cash' or 'bank', opId = tostring(data.opId or ''),
        }))
    end)
end)

RegisterNUICallback('testDrive', function(data, cb)
    if not screen:isOpen() or type(data) ~= 'table' then return cb({ ok = false, code = 'INVALID_INPUT' }) end
    CreateThread(function()
        local res = Veyl.CallbackTimeout('veyl_dealership', 'testDrive', 20000, tostring(data.model or ''))
        reply(cb, res)
        if res.ok then screen:close('testdrive') end
    end)
end)

AddEventHandler('veyl_dealership:open', function() CreateThread(openDealer) end)

---------------------------------------------------------------------------
-- Test drive: the server made the car; this puts you in it, counts down and hands it back
---------------------------------------------------------------------------
local drive = nil   -- { ends, name }

RegisterNetEvent('veyl_dealership:testStart', function(netId, seconds, name)
    CreateThread(function()
        local deadline = GetGameTimer() + 8000
        while not NetworkDoesNetworkIdExist(netId) and GetGameTimer() < deadline do Wait(100) end
        local veh = NetworkDoesNetworkIdExist(netId) and NetToVeh(netId) or 0
        while (veh == 0 or not DoesEntityExist(veh)) and GetGameTimer() < deadline do Wait(100) veh = NetToVeh(netId) end
        if veh ~= 0 and DoesEntityExist(veh) then
            SetPedIntoVehicle(PlayerPedId(), veh, -1)
            SetVehicleEngineOn(veh, true, true, false)
        end
        drive = { ends = GetGameTimer() + seconds * 1000, name = name }
        Veyl.Notify(('Test drive: %s. Press Backspace to hand it back early.'):format(name or 'vehicle'), 'info', 7000)
    end)
end)

RegisterNetEvent('veyl_dealership:testEnd', function(reason)
    drive = nil
    local msg = { time = 'Time is up. Thanks for trying it!', far = 'You went too far from the showroom. The test drive is over.', returned = 'Thanks for trying it.', left = nil }
    if msg[reason] then Veyl.Notify(msg[reason], 'info', 6000) end
end)

CreateThread(function()
    while true do
        local sleep = 500
        if drive then
            sleep = 0
            local left = math.max(0, math.ceil((drive.ends - GetGameTimer()) / 1000))
            BeginTextCommandDisplayHelp('STRING')
            AddTextComponentSubstringPlayerName(('Test drive: ~y~%d:%02d~s~ left. Press ~INPUT_FRONTEND_RRIGHT~ to hand it back.'):format(math.floor(left / 60), left % 60))
            EndTextCommandDisplayHelp(0, false, false, -1)
            if IsControlJustPressed(0, 177) then
                drive = nil
                CreateThread(function() Veyl.NotifyResult(Veyl.CallbackTimeout('veyl_dealership', 'testDriveEnd', 10000)) end)
            end
        end
        Wait(sleep)
    end
end)

CreateThread(function()
    local s = DealershipConfig.Salesperson.coords
    local blip = AddBlipForCoord(s.x, s.y, s.z)
    SetBlipSprite(blip, DealershipConfig.Blip.sprite)
    SetBlipColour(blip, DealershipConfig.Blip.colour)
    SetBlipScale(blip, DealershipConfig.Blip.scale)
    SetBlipAsShortRange(blip, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName('Vehicle Dealership')
    EndTextCommandSetBlipName(blip)
    while GetResourceState('veyl_interact') ~= 'started' do Wait(200) end
    exports.veyl_interact:AddPed({
        id = 'dealer_pdm', model = DealershipConfig.Salesperson.model, coords = s, radius = DealershipConfig.UseRadius,
        icon = 'car', title = DealershipConfig.Label, label = 'Browse vehicles', event = 'veyl_dealership:open',
    })
end)
