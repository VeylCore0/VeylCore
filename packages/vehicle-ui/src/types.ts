// Messages for veyl_garages ('garage:open') and veyl_dealership ('dealer:open').

export type Method = 'cash' | 'bank';

export interface GarageVehicle {
  id: number; model: string; plate: string; name: string; brand?: string; label?: string;
  state: 'out' | 'garaged' | 'impound'; garage?: string; garageLabel?: string;
  fuel: number; engine: number; body: number; // percentages
  impoundFee: number; impoundReason?: string;
  here: boolean; // can be taken out at this garage / released at this impound lot
  out: boolean;  // a live instance exists in the world
  shared?: boolean; ownerName?: string; // someone else's vehicle that was shared with you
  shareCount?: number;                  // how many people your vehicle is shared with
}

export interface GarageOpen {
  kind: 'garage' | 'impound'; placeId: string; title: string;
  vehicles: GarageVehicle[];
  balances: { cash: number; bank: number };
  methods: Method[];
  imagePath?: string; // default nui://veyl_vehicles/web/images (one <model>.webp per model)
}

export interface DealerVehicle { model: string; name: string; brand?: string; price: number; category: string }

export interface TradeIn { id: number; model: string; plate: string; name: string; garageLabel?: string; value: number; condition: number }
export interface FinanceInfo { minPrice: number; downPercents: number[]; terms: number[]; interestPerPayment: number; intervalHours: number; maxMissed: number; maxLoans: number }
export interface Quote { price: number; trade: number; afterTrade: number; dueNow: number; financed: number; terms?: number; payment?: number; total?: number; interest?: number; downPercent?: number; intervalHours?: number }
export interface Loan { id: number; ownedId: number; model: string; name: string; plate: string; price: number; financed: number; total: number; payment: number; balance: number; terms: number; paid: number; paymentsLeft: number; missed: number; nextDue: number; status: string; inSeconds: number; maxMissed: number }
export interface Share { citizenid: string; name: string }
export interface Nearby { id: number; name: string }

export interface DealerOpen {
  finance?: FinanceInfo; tradeIns?: TradeIn[]; testDrive?: { seconds: number }; loans?: Loan[];
  title: string; subtitle: string;
  categories: { id: string; label: string }[];
  vehicles: DealerVehicle[];
  balances: { cash: number; bank: number };
  methods: Method[];
  imagePath?: string; // default nui://veyl_vehicles/web/images (one <model>.webp per model)
}

export const REASONS: Record<string, string> = {
  abandoned: 'Left abandoned', repossessed: 'Repossessed', destroyed: 'Wrecked', deleted: 'Removed', impounded: 'Impounded by staff',
};
