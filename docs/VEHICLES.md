# Vehicles: garages, dealership and mechanic

Three resources build on `veyl_vehicles`. It is the only resource that writes ownership and storage state in
`veyl_player_vehicles`, and the only one that spawns VeylCore vehicles. Keys (`veyl_vehiclekeys`) and fuel (`veyl_fuel`)
are still separate resources that react to its spawn and remove events.

Start order:

```cfg
ensure veyl_vehicles
ensure veyl_vehiclekeys
ensure veyl_fuel
...
ensure veyl_shops
ensure veyl_garages
ensure veyl_dealership
ensure veyl_mechanic
```

## Owned-vehicle service (`veyl_vehicles`)

| Export (server, `Veyl.Await`) | What it guarantees |
| --- | --- |
| `RegisterOwnedVehicle(citizenid, model, { label?, garage?, opId? })` | One row per `opId`, ever. A repeat returns the first vehicle (`existing = true`). The plate is unique |
| `GetOwnedVehicles(citizenid)` | Public rows: id, model, plate, state, garage, fuel/engine/body %, impound fee/reason, `out` |
| `SpawnOwnedVehicle(src, citizenid, ownedId, vector4, { from = 'garaged'\|'impound', garage? })` | Reserves the row first (`state → out` only if it is still where the caller says), so two requests never create two copies. Applies the saved plate, fuel, condition and looks. On a failed spawn the reservation is undone |
| `StoreOwnedVehicle(src, citizenid, netId, garage, props)` | Owner only, nobody inside. Saves fuel, engine and body (read on the server) plus bounded, type-checked looks |
| `ImpoundOwnedVehicle(ownedId, reason, fee)` (plain export) | Staff/police tools. Removes a live copy |

Lifecycle rules:
- **Abandoned:** an owned vehicle that disappears without being parked is impounded with `ImpoundFee` (default $500).
- **Wrecked:** a wrecked owned vehicle is impounded and the wreck is cleared after `WreckClearMs`.
- **Restart:** vehicles that were out when the server stopped go back to their last garage, free.

## Vehicle pictures

`veyl_vehicles/web/images/<model>.webp` holds a picture of every base-game model (all 876 in `veyl_core/shared/vehicles.lua`). The pictures come from the FiveM vehicle-models reference and are resized to 360 px wide, about 9 MB in total. Both the garage list and the dealership cards and detail panel use them. If an add-on model has no picture, the UI falls back to the plain car icon. To add one, drop a `<model>.webp` into that folder.

## Garages (`veyl_garages`)

There are four public garages (Legion Square, Pink Cage, Sandy Shores, Paleto) and the impound lot, each with a blip.

- **Opening:** target the garage sign and choose *Open garage*. The list shows the vehicles parked here, or all your
  vehicles with where they are, plus their fuel, engine and body condition.
- **Taking out:** the client picks the first clear parking space. The server only accepts space numbers from its own
  config.
- **Parking:** target your own empty vehicle within 35 m of a garage and choose *Park in garage*.
- **Impound lot:** pay the release fee (cash or bank) with one `DebitOnce`, keyed by an operation id. A retried release
  reuses that id, so it is never charged twice. If the spawn fails after payment, the vehicle stays at the lot as paid.

## Dealership (`veyl_dealership`)

The dealership is Premium Deluxe Motorsport. Talk to the salesperson (*Browse vehicles*).

- **Catalog and prices:** both come from `veyl_core/shared/vehicles.lua` (`shop = 'pdm'`). It lists all 876 base-game models from the FiveM reference; 549 civilian road vehicles are for sale
  in 12 categories (armed, armoured and arena variants are cataloged but never sold; prices are per-category defaults you can edit).
- **Purchase:** confirm the dialog, then the server runs `DebitOnce('dealer:<citizenid>:<op>')`, then
  `RegisterOwnedVehicle(created_op = same op)`.
  - The car is delivered to the bay if it's clear. Otherwise it's parked at `FallbackGarage` (Legion).
  - A stale price returns `PRICE_CHANGED` with the real price.
  - If registration fails, the payment is refunded once. A retry of a refunded purchase is refused, so it can't become a
    free car.

## Mechanic (`veyl_mechanic`)

The workshop is LS Customs (Burton). The parts counter there is restricted to the mechanic job; its stock is in
`veyl_shops` config.

- **Duty:** *Mechanic menu* at the desk (or `/mechanic` in the workshop) → go on or off duty. Mechanic must be your
  primary job.
- **Repairs:** target a vehicle inside the workshop while on duty. Options only appear when the vehicle needs that
  repair and you carry the part.

  | Option | Part used | Time |
  | --- | --- | --- |
  | Repair engine | Engine Parts | 12 s |
  | Repair bodywork | Body Panels | 10 s |
  | Replace tyres | Tyre Kit | 7 s |
  | Wash vehicle | Cleaning Kit | 5 s |

  The server times the job and removes exactly one part with a durable operation id. The vehicle's owner client applies
  the repair.
- **Invoices:** the mechanic menu → *Send invoice* lets you pick a nearby customer, an amount (up to $25,000) and the
  work done.
  - The customer is notified and uses `/invoices` to pay (cash or bank) or decline.
  - Payment is one `TransferMoney` keyed `invoice:<id>` from the customer to the mechanic's bank, so it can't be paid
    twice. Unpaid invoices stay in `veyl_invoices`.

## Tests run

| Check | Result |
| --- | --- |
| Browser preview: 19 scripted garage / impound / dealer interactions | ✅ 19/19, no page errors |
| Server code in a Lua VM with an in-memory DB and money service: purchase, repeat, refund guard, park, take out, double take-out, impound fee, restart recovery | ✅ 23/23 |
| Mechanic server in a Lua VM: duty, workshop, parts, timing, invoice send/pay/decline | ✅ 19/19 |
| Lua syntax (168 files), all UI builds | ✅ |
| **In-game** | ❌ Not run yet |

## Known limitations

- **Unverified locations:** garage, dealership and workshop coordinates are standard GTA spots that I haven't walked in
  game. They're all in each resource's `config.lua`.
- **Client-reported looks:** saved vehicle looks (mods, colours) are reported by the owner's client when parking. They
  are bounded and type-checked but not verified.
- **Invoice payee:** invoices pay the mechanic personally, because business accounts don't exist yet.
- **Not built yet:** the plan's later items (test drives, financing, trade-ins, shared/job garages). Tuning is done by the tuner shop and towing by the tow job (see BUSINESS.md and CITYLIFE.md).
  The dealership catalog shows a category icon rather than a picture of each vehicle.

## Trunks, gloveboxes, plates, transfers and insurance

- **Trunk:** look at a vehicle (target) → *Open trunk* (30 slots, 120 kg). It must be unlocked, unless you are inside. Motorcycles and bicycles have none. **Glovebox:** `/glovebox` (or a key in Settings → Key Bindings → FiveM) while seated (6 slots, 8 kg). Owned vehicles keep their trunk and glovebox for good (`stash:veh_trunk:own<id>`); every other vehicle (job vehicles, cars from staff menus, NPC cars) uses its real plate (`stash:veh_trunk:p<PLATE>`). This uses a new *keyed stash* in `veyl_inventory`: `RegisterStash({ keyed = true, authorize = ... })`, opened as `<id>@<key>`; the authorize export returns the storage key.
- **Custom plates:** drive into the **plate shop** (Legion, `PlateShop`) and stay seated: 2–8 letters / numbers, $5,000 from the bank, unique. Some words are blocked (`PlateShop.blocked`).
- **Fake plates:** the `fake_plate` item (backroom bench) is used at the back of a vehicle you have keys to; the registered plate is hidden. *Remove fake plate* on the vehicle puts the real one back and returns the item. `exports.veyl_vehicles:GetRealPlate(entity)` gives the real plate.
- **Sell / give:** target your own vehicle → *Sell / give vehicle*, pick a player standing next to it and a price (0 = gift). The buyer confirms and pays from the bank; ownership and keys move to them. Insurance does not transfer.
- **Insurance:** the insurance office (Rockford Hills, `Insurance`) sells cover at $350 a week (up to 8 weeks at a time). An insured vehicle that is wrecked or abandoned goes to the impound **with no fee and fully repaired**. Police impounds are still charged. Column `insured_until` (migration `003_insurance`).

## Dealership: test drives, financing and trade-ins

At the Premium Deluxe Motorsport salesperson, pick a car and:

- **Test drive:** a free, temporary copy of the car waits at the delivery bay for `TestDrive.Seconds` (3 minutes). You are put in the driver's seat, a countdown shows, and Backspace hands it back early. It is taken back when the time is up, when you wander more than `MaxDistance` from the showroom or when you disconnect, and you wait `CooldownSeconds` before the next one. It is never registered to you.
- **Finance:** choose a down payment (10, 20, 30 or 50 %) and a number of payments (5, 10 or 20). You pay the down payment now and the rest in equal payments, one every `Finance.IntervalHours` real hours, taken from your **bank**. The extra cost is `InterestPerPayment` (1 %) of the financed amount per payment: $80,000 over 10 payments is $88,000, so ten payments of $8,800. Only cars from `MinPrice` ($20,000) can be financed and you can have `MaxLoans` (2) open at once. **My loans** shows what is left and lets you pay any amount or pay it all off (the car is then fully yours).
- **Missed payments:** if the bank cannot pay, you are told and it is tried again after `RetryHours`. After `MaxMissed` (3) misses in a row the car is **repossessed**: it goes to the impound lot as *Repossessed* and the outstanding balance (up to the price) is the release fee. The loan is closed.
- **While financed** a car cannot be sold to another player or traded in.
- **Trade-in:** hand in a car that is parked in a garage (and not financed) for a share (`TradeIn.Percent`, 55 %) of its catalog price, lower for a damaged car (average of engine and body condition, never below `MinCondition`). The credit comes off the price before any financing. If the old car cannot be taken at the last moment, the sale is undone and nothing is charged.

Everything is priced and charged by the server. The screen asks for a quote, shows the breakdown and sends the amount it expects; if that differs the purchase is refused and the screen updates. Each payment (and each early payment) has its own money operation id, so nothing is ever charged twice. Exports: `exports.veyl_dealership:HasLoan(ownedId)`; `veyl_vehicles` gained `GetOwnedVehicle` and `RemoveOwnedVehicle`.

## Shared vehicles

In a garage, **Share** on one of your vehicles lets players standing next to you use it: they see it in their own garage list (marked *Shared by you*), can take it out of any garage (it is spawned for its owner and they get its keys while it is out) and park it again. Up to `Sharing.MaxMembers` (4) people per vehicle. Only the owner can sell it, transfer it or release it from the impound lot, and the owner can remove anyone at any time; the borrower can also **Leave**. `Sharing.Enabled = false` switches it off. Table `veyl_garage_shares`.

## Job garages

`veyl_departments` now has garages for the civilian jobs as well as police and EMS: **mechanic** (LS Customs: flatbed, tow truck, utility truck), **tow** (tow yard), **taxi** (Downtown Cab Co.) and **delivery** (GoPostal depot). Same rules: on duty, one company vehicle each with keys, rank-locked vehicles by grade, taken back with *Return to garage* or when you go off duty. Edit or add jobs in `veyl_departments/config.lua`; the coordinates are starting values, so check them with `/vcoords`.

Tests: the dealership logic (47 checks) and the sharing rules (21 checks) run against a real database; the screens have 19 browser checks. Not tested in game: the test drive itself (seating, the countdown, the leash), the repossession going into the impound lot, sharing keys on a live vehicle and the job garage coordinates.
