DealershipConfig = {
    Shop = 'pdm',                                  -- veyl_core/shared/vehicles.lua entries with shop = 'pdm' are for sale
    Label = 'Premium Deluxe Motorsport',
    Subtitle = 'New vehicles, registered to you on purchase.',
    PaymentMethods = { 'cash', 'bank' },
    UseRadius = 3.0,

    -- Salesperson inside the showroom and the delivery bay outside. Adjust if your map edits move the showroom.
    Salesperson = { model = 'cs_siemonyetarian', coords = vector4(-56.48, -1096.32, 26.42, 117.0) },
    Delivery = vector4(-56.79, -1109.85, 26.43, 71.5),
    -- If the delivery bay is blocked, the new vehicle is registered and parked here instead (garage id from veyl_garages).
    FallbackGarage = 'legion',

    Blip = { sprite = 326, colour = 27, scale = 0.75 },

    Categories = {
        { id = 'compacts', label = 'Compacts' }, { id = 'sedans', label = 'Sedans' }, { id = 'coupes', label = 'Coupes' },
        { id = 'suvs', label = 'SUVs' }, { id = 'muscle', label = 'Muscle' }, { id = 'sportsclassics', label = 'Classics' },
        { id = 'sports', label = 'Sports' }, { id = 'super', label = 'Super' }, { id = 'offroad', label = 'Off-road' },
        { id = 'motorcycles', label = 'Motorcycles' }, { id = 'vans', label = 'Vans' }, { id = 'cycles', label = 'Bicycles' },
    },

    -- Test drives: a temporary copy of the car at the delivery bay for a few minutes. Free, with a cooldown, one at a time. It is taken back
    -- when the time is up, when you wander too far from the showroom or when you disconnect.
    TestDrive = { Enabled = true, Seconds = 180, CooldownSeconds = 90, MaxDistance = 1200.0, PlatePrefix = 'TEST', Spawn = vector4(-56.79, -1109.85, 26.43, 71.5) },

    -- Financing: pay a share now (the down payment) and the rest in equal payments taken from your bank account. The extra cost is
    -- InterestPerPayment of the financed amount for every payment (0.01 and 10 payments = 10 % on top). Miss MaxMissed payments in a row and
    -- the car is repossessed: it goes to the impound lot and the outstanding balance is the release fee.
    Finance = {
        Enabled = true,
        MinPrice = 20000,                          -- cheaper cars cannot be financed
        DownPercents = { 10, 20, 30, 50 },
        Terms = { 5, 10, 20 },                     -- number of payments
        InterestPerPayment = 0.01,
        IntervalHours = 24,                        -- real hours between payments
        RetryHours = 6,                            -- after a payment fails (not enough money) it is tried again after this long
        MaxMissed = 3,
        MaxLoans = 2,                              -- loans open at once per player
    },

    -- Trade-ins: swap a car parked in a garage (and not being financed) for credit towards the new one. The value is a share of the
    -- catalog price, lower for a damaged car (the average of engine and body condition, never below MinCondition).
    TradeIn = { Enabled = true, Percent = 0.55, MinCondition = 0.5 },
}
