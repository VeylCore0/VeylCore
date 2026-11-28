-- veyl_dealership server: catalog, test drives, financing, trade-ins and purchases. Prices come from veyl_core's vehicle catalog (server side).
-- A purchase is one operation id 'dealer:<citizenid>:<client op>':
--   DebitOnce(op) -> RegisterOwnedVehicle(created_op = op) -> loan row (financed) -> remove the trade-in -> deliver (spawn) or park in the fallback garage.
-- Repeating the same op never charges twice and never registers a second vehicle. If anything after the charge fails, what was done is undone
-- and the charge is refunded once (op .. ':refund').

local D = DealershipConfig
local F, T, TD = D.Finance, D.TradeIn, D.TestDrive

Veyl.Startup({ 'veyl_core', 'veyl_vehicles' }, function()
    return Veyl.Migrate({
        { id = '001_loans', sql = {
            [[CREATE TABLE IF NOT EXISTS veyl_dealer_loans (
                id INT UNSIGNED NOT NULL AUTO_INCREMENT,
                citizenid VARCHAR(16) NOT NULL,
                owned_id INT UNSIGNED NOT NULL,
                model VARCHAR(64) NOT NULL,
                plate VARCHAR(8) NOT NULL,
                price INT UNSIGNED NOT NULL,
                down INT UNSIGNED NOT NULL,
                trade INT UNSIGNED NOT NULL DEFAULT 0,
                financed INT UNSIGNED NOT NULL,
                total INT UNSIGNED NOT NULL,
                terms TINYINT UNSIGNED NOT NULL,
                payment INT UNSIGNED NOT NULL,
                balance INT UNSIGNED NOT NULL,
                paid_count TINYINT UNSIGNED NOT NULL DEFAULT 0,
                missed TINYINT UNSIGNED NOT NULL DEFAULT 0,
                next_due INT UNSIGNED NOT NULL,
                status ENUM('active','paid','defaulted') NOT NULL DEFAULT 'active',
                created_op VARCHAR(100) NOT NULL,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                PRIMARY KEY (id),
                UNIQUE KEY uq_op (created_op),
                KEY idx_citizen (citizenid, status),
                KEY idx_due (status, next_due),
                KEY idx_owned (owned_id)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
        } },
    })
end)

local function core(name, ...) return Veyl.Await('veyl_core', name, 15000, ...) end
local function vehicles(name, ...) return Veyl.Await('veyl_vehicles', name, 20000, ...) end
local function now() return os.time() end

local function forSale()
    local out = {}
    for model, def in pairs(exports.veyl_core:GetVehicles()) do
        if def.shop == D.Shop and (tonumber(def.price) or 0) > 0 then out[model] = def end
    end
    return out
end

local function nearCounter(src)
    local pc, c = Veyl.GetPlayerCoords(src), D.Salesperson.coords
    return pc ~= nil and #(pc - vector3(c.x, c.y, c.z)) <= D.UseRadius + 4.0
end

local function balancesOf(src)
    local pd = Veyl.GetPlayerData(src)
    return { cash = pd and pd.money.cash or 0, bank = pd and pd.money.bank or 0 }
end

local function displayName(def) return ((def.brand or '') .. ' ' .. def.name):gsub('^%s+', '') end

local function notifyCid(cid, text, kind)
    local src = exports.veyl_core:GetSourceByCitizenId(cid)
    if src then Veyl.Notify(src, text, kind or 'info', 9000) end
end

---------------------------------------------------------------------------
-- Loans
---------------------------------------------------------------------------
local function activeLoanFor(ownedId)
    return MySQL.single.await("SELECT id FROM veyl_dealer_loans WHERE owned_id = ? AND status = 'active'", { ownedId })
end

exports('HasLoan', function(ownedId) return activeLoanFor(tonumber(ownedId) or 0) ~= nil end)

local function loanView(r)
    local def = exports.veyl_core:GetVehicles()[r.model]
    local left = r.payment > 0 and math.ceil(r.balance / r.payment) or 0
    return { id = r.id, ownedId = r.owned_id, model = r.model, name = def and displayName(def) or r.model, plate = r.plate, price = r.price,
        financed = r.financed, total = r.total, payment = r.payment, balance = r.balance, terms = r.terms, paid = r.paid_count, paymentsLeft = left,
        missed = r.missed, nextDue = r.next_due, status = r.status, inSeconds = math.max(0, r.next_due - now()), maxMissed = F.MaxMissed }
end

local function myLoans(cid)
    local out = {}
    for _, r in ipairs(MySQL.query.await("SELECT * FROM veyl_dealer_loans WHERE citizenid = ? AND status = 'active' ORDER BY id", { cid }) or {}) do out[#out + 1] = loanView(r) end
    return out
end

--- One scheduled payment. Idempotent: the money operation id names this very payment, so a crash between the charge and the update repeats
--- the same charge (a no-op) and then records it.
local function takePayment(r)
    local amount = math.min(r.payment, r.balance)
    local op = ('dealerloan:%d:p%d:m%d'):format(r.id, r.paid_count, r.missed)
    local pay = core('DebitOnce', r.citizenid, 'bank', amount, ('Vehicle loan payment %s'):format(r.plate), op)
    if pay.ok or pay.code == 'DUPLICATE_OPERATION' then
        local balance = r.balance - amount
        local n = MySQL.update.await([[UPDATE veyl_dealer_loans SET balance = ?, paid_count = paid_count + 1, missed = 0, next_due = ?,
            status = IF(? <= 0, 'paid', 'active') WHERE id = ? AND status = 'active' AND paid_count = ?]],
            { balance, now() + F.IntervalHours * 3600, balance, r.id, r.paid_count })
        if n == 1 then
            notifyCid(r.citizenid, balance <= 0 and ('Your %s is paid off. It is all yours.'):format(r.plate) or ('Loan payment of $%d taken for %s.'):format(amount, r.plate), 'success')
        end
        return 'paid'
    end
    if pay.code == 'TIMEOUT' then return 'later' end
    -- Not enough money: another try after RetryHours, and after MaxMissed misses the car is repossessed.
    local missed = r.missed + 1
    if missed >= F.MaxMissed then
        local fee = math.min(r.balance, r.price)
        local n = MySQL.update.await("UPDATE veyl_dealer_loans SET status = 'defaulted', missed = ? WHERE id = ? AND status = 'active'", { missed, r.id })
        if n == 1 then
            exports.veyl_vehicles:ImpoundOwnedVehicle(r.owned_id, 'repossessed', fee)
            notifyCid(r.citizenid, ('Your %s was repossessed after %d missed payments. Release it from the impound lot for $%d.'):format(r.plate, missed, fee), 'error')
            print(('[veyl_dealership] loan %d repossessed (%s), fee %d'):format(r.id, r.plate, fee))
        end
        return 'repossessed'
    end
    MySQL.update.await('UPDATE veyl_dealer_loans SET missed = ?, next_due = ? WHERE id = ? AND status = \'active\'', { missed, now() + F.RetryHours * 3600, r.id })
    notifyCid(r.citizenid, ('Your loan payment of $%d for %s failed (%d of %d missed). Put money in your bank account.'):format(math.min(r.payment, r.balance), r.plate, missed, F.MaxMissed), 'error')
    return 'missed'
end

--- Runs the payments that are due. Exposed so it can be called by a test or a staff command.
function ProcessLoans()
    local did = 0
    for _, r in ipairs(MySQL.query.await("SELECT * FROM veyl_dealer_loans WHERE status = 'active' AND next_due <= ? ORDER BY next_due LIMIT 50", { now() }) or {}) do
        local ok, res = pcall(takePayment, r)
        if not ok then print(('^1[veyl_dealership] loan %d error: %s^7'):format(r.id, tostring(res))) else did = did + 1 end
    end
    return did
end

CreateThread(function()
    while not Veyl.IsReady() do Wait(1000) end
    while true do
        Wait(60000)
        if F.Enabled then ProcessLoans() end
    end
end)

---------------------------------------------------------------------------
-- Trade-ins and quotes
---------------------------------------------------------------------------
--- The cars of this player that can be traded in, with what the dealer would give for each.
local function tradeCandidates(cid)
    local out = {}
    if not T.Enabled then return out end
    local res = vehicles('GetOwnedVehicles', cid)
    if not (res and res.ok) then return out end
    local catalog = exports.veyl_core:GetVehicles()
    for _, v in ipairs(res.data) do
        local def = catalog[v.model]
        if v.state == 'garaged' and not v.out and def and (tonumber(def.price) or 0) > 0 and not activeLoanFor(v.id) then
            local condition = math.max(T.MinCondition, math.min(1.0, ((v.engine or 100) + (v.body or 100)) / 200))
            local value = math.floor(def.price * T.Percent * condition / 10) * 10
            out[#out + 1] = { id = v.id, model = v.model, plate = v.plate, name = displayName(def), garageLabel = v.garage, value = value, condition = math.floor(condition * 100) }
        end
    end
    return out
end

local function tradeRow(cid, ownedId)
    if ownedId == nil then return nil end
    for _, t in ipairs(tradeCandidates(cid)) do if t.id == ownedId then return t end end
    return false
end

local function contains(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end

--- Works out what a purchase costs. fin = { down = percent, terms = n } or nil. Returns the numbers, or nil + an error response.
local function quote(cid, def, trade, fin)
    local price = def.price
    local credit = trade and math.min(trade.value, price) or 0
    local after = price - credit
    local q = { price = price, trade = credit, afterTrade = after, dueNow = after, financed = 0 }
    if not fin then return q end
    if not F.Enabled then return nil, Veyl.Err('UNAVAILABLE', 'Financing is not offered') end
    if price < F.MinPrice then return nil, Veyl.Err('UNAVAILABLE', ('Only cars from $%d can be financed'):format(F.MinPrice)) end
    if type(fin) ~= 'table' or type(fin.down) ~= 'number' or type(fin.terms) ~= 'number' or not contains(F.DownPercents, fin.down) or not contains(F.Terms, fin.terms) then
        return nil, Veyl.Err('INVALID_INPUT', 'Choose a down payment and a term')
    end
    local open = MySQL.scalar.await("SELECT COUNT(*) FROM veyl_dealer_loans WHERE citizenid = ? AND status = 'active'", { cid }) or 0
    if open >= F.MaxLoans then return nil, Veyl.Err('LIMIT', ('You can have %d loans open at once'):format(F.MaxLoans)) end
    local terms = fin.terms
    local down = math.ceil(after * fin.down / 100)
    local financed = after - down
    if financed < 1 then return nil, Veyl.Err('INVALID_INPUT', 'There is nothing left to finance') end
    -- Round the total to whole dollars first: float error must not add a dollar to every payment.
    local payment = math.ceil(math.floor(financed * (1 + F.InterestPerPayment * terms) + 0.5) / terms)
    q.dueNow, q.financed, q.terms, q.payment, q.total = down, financed, terms, payment, payment * terms
    q.interest = q.total - financed
    q.downPercent = fin.down
    q.intervalHours = F.IntervalHours
    return q
end

---------------------------------------------------------------------------
-- Catalog
---------------------------------------------------------------------------
Veyl.RegisterCallback('catalog', function(src, citizenid)
    if not nearCounter(src) then return Veyl.Err('TOO_FAR', 'Talk to the salesperson') end
    local list = {}
    for model, def in pairs(forSale()) do
        list[#list + 1] = { model = model, name = def.name, brand = def.brand, price = def.price, category = def.category }
    end
    table.sort(list, function(a, b) if a.category ~= b.category then return a.category < b.category end return a.price < b.price end)
    return Veyl.Ok({
        title = D.Label, subtitle = D.Subtitle, categories = D.Categories,
        vehicles = list, balances = balancesOf(src), methods = D.PaymentMethods,
        finance = F.Enabled and { minPrice = F.MinPrice, downPercents = F.DownPercents, terms = F.Terms, interestPerPayment = F.InterestPerPayment,
            intervalHours = F.IntervalHours, maxMissed = F.MaxMissed, maxLoans = F.MaxLoans } or nil,
        tradeIns = tradeCandidates(citizenid),
        testDrive = TD.Enabled and { seconds = TD.Seconds } or nil,
        loans = myLoans(citizenid),
    })
end, { cooldown = 750 })

--- quote({ model, tradeIn?, finance? = { down, terms } }) -> the breakdown the screen shows before you confirm.
Veyl.RegisterCallback('quote', function(src, citizenid, req)
    if type(req) ~= 'table' or not nearCounter(src) then return Veyl.Err('TOO_FAR', 'Talk to the salesperson') end
    local def = Veyl.Validate.str(req.model, 1, 64) and forSale()[req.model]
    if not def then return Veyl.Err('NOT_FOUND', 'That vehicle is not for sale') end
    local trade = tradeRow(citizenid, req.tradeIn)
    if trade == false then return Veyl.Err('INVALID_STATE', 'That vehicle cannot be traded in') end
    local q, err = quote(citizenid, def, trade, req.finance)
    if not q then return err end
    return Veyl.Ok(q)
end, { cooldown = 300 })

---------------------------------------------------------------------------
-- Purchase
---------------------------------------------------------------------------
--- purchase({ model, method, opId, expectedPrice, expectedDue, deliver = bool, tradeIn? = ownedId, finance? = { down, terms } })
Veyl.RegisterCallback('purchase', function(src, citizenid, req)
    if type(req) ~= 'table' then return Veyl.Err('INVALID_INPUT', 'Invalid request') end
    if not nearCounter(src) then return Veyl.Err('TOO_FAR', 'Talk to the salesperson') end
    local def = Veyl.Validate.str(req.model, 1, 64) and forSale()[req.model]
    if not def then return Veyl.Err('NOT_FOUND', 'That vehicle is not for sale') end
    if not Veyl.Validate.oneOf(req.method, D.PaymentMethods) then return Veyl.Err('INVALID_INPUT', 'Choose cash or bank') end
    if not Veyl.Validate.str(req.opId, 8, 64, '^[%w%-]+$') then return Veyl.Err('INVALID_INPUT', 'Missing operation id') end
    if tonumber(req.expectedPrice) ~= def.price then
        return Veyl.Err('PRICE_CHANGED', ('The price is now $%d'):format(def.price), { price = def.price })
    end
    local op = ('dealer:%s:%s'):format(citizenid, req.opId)

    local trade = tradeRow(citizenid, req.tradeIn)
    if trade == false then return Veyl.Err('INVALID_STATE', 'That vehicle cannot be traded in') end
    local q, qerr = quote(citizenid, def, trade, req.finance)
    if not q then return qerr end
    if req.expectedDue ~= nil and tonumber(req.expectedDue) ~= q.dueNow then
        return Veyl.Err('PRICE_CHANGED', ('The amount due now is $%d'):format(q.dueNow), { price = def.price, dueNow = q.dueNow })
    end

    if q.dueNow > 0 then
        local pay = core('DebitOnce', citizenid, req.method, q.dueNow, ('Vehicle purchase: ' .. displayName(def)), op)
        if not pay.ok and pay.code ~= 'DUPLICATE_OPERATION' then
            if pay.code == 'TIMEOUT' then return Veyl.Err('PENDING', 'Payment is being verified. Press Buy again to check.') end
            return pay
        end
        if pay.code == 'DUPLICATE_OPERATION' then
            -- A repeat of an earlier attempt: if that attempt was refunded, it must not turn into a free vehicle now.
            local refunded = core('GetMoneyOperation', op .. ':refund')
            if refunded.ok and refunded.data then return Veyl.Err('INVALID_STATE', 'That purchase was refunded. Start a new purchase.') end
        end
    end
    local function refund(why)
        if q.dueNow > 0 then
            local r = core('CreditOnce', citizenid, req.method, q.dueNow, ('Refund: %s'):format(why), op .. ':refund')
            print(('^1[veyl_dealership] %s for %s (%s); refund: %s^7'):format(why, citizenid, op, tostring(r.ok or r.code)))
        end
    end

    local reg = vehicles('RegisterOwnedVehicle', citizenid, req.model, { label = def.name, garage = D.FallbackGarage, opId = op })
    if not reg.ok then
        refund(def.name .. ' registration failed')
        return Veyl.Err('DATABASE_ERROR', 'The sale could not be completed; you have been refunded')
    end
    if reg.data.existing then
        return Veyl.Ok({ plate = reg.data.plate, delivered = false, balances = balancesOf(src) },
            ('You already bought this %s (plate %s).'):format(def.name, reg.data.plate))
    end
    local newId = reg.data.ownedId

    if req.finance then
        local ok = pcall(MySQL.insert.await, [[INSERT INTO veyl_dealer_loans (citizenid, owned_id, model, plate, price, down, trade, financed, total, terms, payment, balance, next_due, created_op)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]],
            { citizenid, newId, req.model, reg.data.plate, def.price, q.dueNow, q.trade, q.financed, q.total, q.terms, q.payment, q.total, now() + F.IntervalHours * 3600, op })
        if not ok then
            vehicles('RemoveOwnedVehicle', citizenid, newId)
            refund('the loan could not be set up')
            return Veyl.Err('DATABASE_ERROR', 'The loan could not be set up; you have been refunded')
        end
    end
    if trade then
        local gone = vehicles('RemoveOwnedVehicle', citizenid, trade.id)
        if not gone.ok then
            -- The old car moved or was taken in the meantime: undo the sale.
            MySQL.update.await("DELETE FROM veyl_dealer_loans WHERE created_op = ?", { op })
            vehicles('RemoveOwnedVehicle', citizenid, newId)
            refund('the trade-in could not be completed')
            return Veyl.Err('INVALID_STATE', 'The vehicle you wanted to trade in is no longer in a garage. Nothing was charged.')
        end
        Veyl.Audit(src, 'vehicle_tradein', { traded = trade.id, plate = trade.plate, value = q.trade, op = op })
    end
    Veyl.Audit(src, 'vehicle_purchase', { model = req.model, price = def.price, dueNow = q.dueNow, financed = q.financed, trade = q.trade, plate = reg.data.plate, op = op })

    local suffix = req.finance and (' It is financed: $%d every %d hours for %d payments.'):format(q.payment, F.IntervalHours, q.terms) or ''
    -- Deliver to the bay when the client says it's clear; otherwise (or on failure) it waits in the fallback garage.
    if req.deliver then
        local spawned = vehicles('SpawnOwnedVehicle', src, citizenid, newId, D.Delivery, { from = 'garaged', garage = D.FallbackGarage })
        if spawned.ok then
            return Veyl.Ok({ plate = reg.data.plate, delivered = true, balances = balancesOf(src) },
                ('Bought the %s (plate %s). It is outside.%s'):format(def.name, reg.data.plate, suffix))
        end
    end
    return Veyl.Ok({ plate = reg.data.plate, delivered = false, balances = balancesOf(src) },
        ('Bought the %s (plate %s). Collect it from the garage.%s'):format(def.name, reg.data.plate, suffix))
end, { cooldown = 2000 })

---------------------------------------------------------------------------
-- Loans: look and pay early
---------------------------------------------------------------------------
Veyl.RegisterCallback('loans', function(src, citizenid)
    return Veyl.Ok({ loans = myLoans(citizenid), balances = balancesOf(src) })
end, { cooldown = 500 })

--- loanPay({ id, amount | 'all', method, opId }): pays some or all of what is left. Taken from your bank or cash at once.
Veyl.RegisterCallback('loanPay', function(src, citizenid, req)
    if type(req) ~= 'table' or not Veyl.Validate.int(req.id, 1) then return Veyl.Err('INVALID_INPUT', 'Invalid request') end
    if not Veyl.Validate.oneOf(req.method, D.PaymentMethods) then return Veyl.Err('INVALID_INPUT', 'Choose cash or bank') end
    if not Veyl.Validate.str(req.opId, 8, 64, '^[%w%-]+$') then return Veyl.Err('INVALID_INPUT', 'Missing operation id') end
    local r = MySQL.single.await("SELECT * FROM veyl_dealer_loans WHERE id = ? AND citizenid = ? AND status = 'active'", { req.id, citizenid })
    if not r then return Veyl.Err('NOT_FOUND', 'No such open loan') end
    local amount = req.amount == 'all' and r.balance or math.floor(tonumber(req.amount) or 0)
    if amount < 1 or amount > r.balance then return Veyl.Err('INVALID_INPUT', ('Pay between $1 and $%d'):format(r.balance)) end
    local op = ('dealerloanpay:%d:%s'):format(r.id, req.opId)
    local pay = core('DebitOnce', citizenid, req.method, amount, ('Vehicle loan payment %s'):format(r.plate), op)
    if not pay.ok and pay.code ~= 'DUPLICATE_OPERATION' then
        if pay.code == 'TIMEOUT' then return Veyl.Err('PENDING', 'Payment is being verified. Try again in a moment.') end
        return pay
    end
    local n = MySQL.update.await([[UPDATE veyl_dealer_loans SET status = IF(balance - ? <= 0, 'paid', 'active'), balance = balance - ?
        WHERE id = ? AND citizenid = ? AND status = 'active' AND balance >= ?]], { amount, amount, r.id, citizenid, amount })
    if n ~= 1 then
        core('CreditOnce', citizenid, req.method, amount, 'Refund: loan changed', op .. ':refund')
        return Veyl.Err('INVALID_STATE', 'The loan changed. You were not charged.')
    end
    Veyl.Audit(src, 'loan_payment', { loan = r.id, amount = amount, plate = r.plate })
    local left = MySQL.single.await('SELECT * FROM veyl_dealer_loans WHERE id = ?', { r.id })
    return Veyl.Ok({ loans = myLoans(citizenid), balances = balancesOf(src) }, left.status == 'paid' and ('%s is paid off. It is all yours.'):format(r.plate) or ('Paid $%d.'):format(amount))
end, { cooldown = 1200 })

---------------------------------------------------------------------------
-- Test drives
---------------------------------------------------------------------------
local drives = {}       -- [src] = { vehicleId, cid, ends }
local lastDrive = {}    -- [citizenid] = os.time()

local function endDrive(src, reason)
    local d = drives[src]
    if not d then return end
    drives[src] = nil
    pcall(function() exports.veyl_vehicles:DeleteVehicle(d.vehicleId) end)
    if GetPlayerName(src) then
        local c = D.Delivery
        SetEntityCoords(GetPlayerPed(src), c.x, c.y, c.z + 0.5, false, false, false, false)
        TriggerClientEvent('veyl_dealership:testEnd', src, reason)
    end
end

--- testDrive(model): a free temporary copy at the bay.
Veyl.RegisterCallback('testDrive', function(src, citizenid, model)
    if not TD.Enabled then return Veyl.Err('UNAVAILABLE', 'Test drives are not offered') end
    if not nearCounter(src) then return Veyl.Err('TOO_FAR', 'Talk to the salesperson') end
    local def = Veyl.Validate.str(model, 1, 64) and forSale()[model]
    if not def then return Veyl.Err('NOT_FOUND', 'That vehicle is not for sale') end
    if drives[src] then return Veyl.Err('INVALID_STATE', 'You are already on a test drive') end
    local wait = (lastDrive[citizenid] or 0) + TD.CooldownSeconds - now()
    if wait > 0 then return Veyl.Err('RATE_LIMITED', ('Wait %d seconds before another test drive'):format(wait)) end
    lastDrive[citizenid] = now()
    local res = vehicles('SpawnAuthorizedVehicle', { model = model, coords = TD.Spawn, citizenid = citizenid, temporary = true, platePrefix = TD.PlatePrefix, fuel = 100.0 })
    if not res.ok then lastDrive[citizenid] = nil return Veyl.Err('BLOCKED', 'The bay is blocked. Try again in a moment.') end
    drives[src] = { vehicleId = res.data.vehicleId, cid = citizenid, ends = now() + TD.Seconds }
    Veyl.Audit(src, 'test_drive', { model = model })
    TriggerClientEvent('veyl_dealership:testStart', src, res.data.netId, TD.Seconds, displayName(def))
    return Veyl.Ok({ seconds = TD.Seconds }, ('Take the %s for a spin. You have %d seconds.'):format(def.name, TD.Seconds))
end, { cooldown = 1500 })

--- testDriveEnd(): the player hands the car back early.
Veyl.RegisterCallback('testDriveEnd', function(src)
    if not drives[src] then return Veyl.Err('INVALID_STATE', 'You are not on a test drive') end
    endDrive(src, 'returned')
    return Veyl.Ok(nil, 'Thanks for trying it.')
end, { cooldown = 500 })

CreateThread(function()
    while true do
        Wait(2000)
        for src, d in pairs(drives) do
            if not GetPlayerName(src) then
                drives[src] = nil
                pcall(function() exports.veyl_vehicles:DeleteVehicle(d.vehicleId) end)
            elseif now() >= d.ends then
                endDrive(src, 'time')
            else
                local pc, c = Veyl.GetPlayerCoords(src), D.Salesperson.coords
                if pc and #(pc - vector3(c.x, c.y, c.z)) > TD.MaxDistance then endDrive(src, 'far') end
            end
        end
    end
end)

AddEventHandler('playerDropped', function() endDrive(source, 'left') end)
