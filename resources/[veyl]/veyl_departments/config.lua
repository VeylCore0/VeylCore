-- veyl_departments: vehicle garages and supply lockers for emergency services, and job garages for the civilian jobs. On-duty members only.
-- grade = the lowest job grade allowed. Locations are for the base-game Mission Row PD and Pillbox Hill: move them
-- to your MLOs if they differ.

DepartmentsConfig = {
    Departments = {
        police = {
            label = 'LSPD', jobs = { 'police' }, platePrefix = 'LSPD',
            garage = {
                menu = vector3(454.6, -1017.4, 28.4),
                spawn = vector4(448.16, -1017.41, 28.56, 90.65),
                vehicles = {
                    { model = 'police', label = 'Police Cruiser', grade = 0 },
                    { model = 'police2', label = 'Police Buffalo', grade = 1 },
                    { model = 'police3', label = 'Police Interceptor', grade = 1 },
                    { model = 'policeb', label = 'Police Bike', grade = 1 },
                    { model = 'policet', label = 'Police Transporter', grade = 1 },
                    { model = 'fbi', label = 'Unmarked Buffalo', grade = 2 },
                    { model = 'fbi2', label = 'Unmarked Granger', grade = 2 },
                },
            },
            supplies = {
                coords = vector3(461.4, -981.0, 30.69), label = 'Equipment locker', cooldownSeconds = 600,
                items = {
                    { item = 'radio', count = 1 },
                    { item = 'flashlight', count = 1 },
                    { item = 'first_aid_kit', count = 1 },
                    { item = 'gauze', count = 3 },
                    { item = 'bandage', count = 5 },
                    { item = 'door_ram', count = 1, grade = 1 },
                },
            },
        },
        ems = {
            label = 'EMS', jobs = { 'ambulance' }, platePrefix = 'EMS',
            garage = {
                menu = vector3(299.0, -576.3, 43.26),
                spawn = vector4(294.58, -574.76, 43.18, 35.79),
                vehicles = {
                    { model = 'ambulance', label = 'Ambulance', grade = 0 },
                    { model = 'lguard', label = 'Response Truck', grade = 1 },
                },
            },
            supplies = {
                coords = vector3(306.3, -601.5, 43.28), label = 'Medical supplies', cooldownSeconds = 600,
                items = {
                    { item = 'medkit', count = 3 },
                    { item = 'gauze', count = 10 },
                    { item = 'painkillers', count = 5 },
                    { item = 'first_aid_kit', count = 3 },
                    { item = 'bandage', count = 10 },
                    { item = 'radio', count = 1 },
                },
            },
        },

        -- Job garages for the civilian jobs: the same menu, one company vehicle each (keys included), taken back by the Return to garage option
        -- or when you go off duty. grade = the lowest job grade that may take it. No supplies locker here (leave out `supplies`).
        -- These coordinates are starting values near each business: stand where the menu should be and use /vcoords (veyl_admin) to adjust.
        mechanic = {
            label = 'LS Customs', jobs = { 'mechanic' }, platePrefix = 'MECH',
            garage = {
                menu = vector3(-354.2, -128.4, 38.7),
                spawn = vector4(-357.9, -122.4, 38.5, 160.0),
                vehicles = {
                    { model = 'flatbed', label = 'Flatbed Tow Truck', grade = 0 },
                    { model = 'towtruck2', label = 'Tow Truck', grade = 0 },
                    { model = 'utillitruck3', label = 'Utility Truck', grade = 1 },
                },
            },
        },
        tow = {
            label = 'Tow Yard', jobs = { 'tow' }, platePrefix = 'TOW',
            garage = {
                menu = vector3(396.5, -1626.5, 29.3),
                spawn = vector4(412.6, -1651.9, 29.3, 230.0),
                vehicles = {
                    { model = 'towtruck', label = 'Tow Truck', grade = 0 },
                    { model = 'flatbed', label = 'Flatbed', grade = 0 },
                },
            },
        },
        taxi = {
            label = 'Downtown Cab Co.', jobs = { 'taxi' }, platePrefix = 'CAB',
            garage = {
                menu = vector3(903.9, -163.9, 74.1),
                spawn = vector4(908.6, -183.2, 74.3, 235.0),
                vehicles = {
                    { model = 'taxi', label = 'Taxi', grade = 0 },
                },
            },
        },
        delivery = {
            label = 'GoPostal Depot', jobs = { 'delivery' }, platePrefix = 'POST',
            garage = {
                menu = vector3(76.0, 112.5, 81.17),
                spawn = vector4(68.9, 118.5, 79.1, 158.0),
                vehicles = {
                    { model = 'speedo', label = 'Delivery Van', grade = 0 },
                    { model = 'boxville2', label = 'Box Truck', grade = 1 },
                },
            },
        },
    },
    ReturnDistance = 25.0,   -- how close to the garage a department vehicle must be to return it
}
