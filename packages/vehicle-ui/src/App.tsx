import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { BrandHeader, CloseHint, Icon, RadioCard, SearchBox, StateView, Tabs, announceReady, money, newOpId, nui, useNuiMessage } from '@veyl/ui';
import { REASONS, type DealerOpen, type DealerVehicle, type GarageOpen, type GarageVehicle, type Loan, type Method, type Nearby, type Quote, type Share, type TradeIn } from './types';

type Toast = { kind: 'error' | 'success'; text: string } | null;

function useToast() {
  const [toast, setToast] = useState<Toast>(null);
  const timer = useRef<number>();
  const say = useCallback((kind: 'error' | 'success', text: string) => {
    setToast({ kind, text });
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setToast(null), 3800);
  }, []);
  return { toast, say };
}

/** Escape closes (or blurs a focused input first). */
function useEscape(active: boolean, onEscape: () => void) {
  useEffect(() => {
    if (!active) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') return;
      if ((e.target as HTMLElement).tagName === 'INPUT') (e.target as HTMLElement).blur(); else onEscape();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [active, onEscape]);
}

export function App() {
  const [garage, setGarage] = useState<GarageOpen | null>(null);
  const [dealer, setDealer] = useState<DealerOpen | null>(null);
  useEffect(() => announceReady(), []);
  useNuiMessage<GarageOpen>('garage:open', (d) => { setDealer(null); setGarage(d); });
  useNuiMessage<DealerOpen>('dealer:open', (d) => { setGarage(null); setDealer(d); });
  useNuiMessage('garage:close', () => setGarage(null));
  useNuiMessage('dealer:close', () => setDealer(null));
  if (garage) return <GarageScreen data={garage} />;
  if (dealer) return <DealerScreen data={dealer} />;
  return null;
}

/** Picture of a base-game model (veyl_vehicles/web/images/<model>.webp); falls back to a line icon (add-on vehicles). */
const IMAGE_BASE = 'nui://veyl_vehicles/web/images';
function VehicleImage({ model, base, fallback, size, className }: { model: string; base?: string; fallback: string; size: string; className: string }) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [model]);
  const safe = /^[a-z0-9_]+$/i.test(model);
  return (
    <div className={className}>
      {safe && !failed
        ? <img src={`${base ?? IMAGE_BASE}/${model.toLowerCase()}.webp`} alt="" loading="lazy" draggable={false} onError={() => setFailed(true)} />
        : <Icon name={fallback} size={size} strokeWidth={1.2} />}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Garage / impound
// ---------------------------------------------------------------------------
function Bar({ label, value, icon }: { label: string; value: number; icon: string }) {
  const tone = value < 25 ? 'danger' : value < 50 ? 'warn' : '';
  return (
    <div className={`vh-bar ${tone}`} title={`${label} ${value}%`}>
      <Icon name={icon} size="0.85rem" />
      <div className="track"><span style={{ width: `${Math.max(0, Math.min(100, value))}%` }} /></div>
      <span className="pct">{value}%</span>
    </div>
  );
}

function statusOf(v: GarageVehicle, impound: boolean): { text: string; tone: string } {
  if (v.state === 'impound') return { text: impound ? `Impounded · ${money(v.impoundFee)}` : 'At the impound lot', tone: 'danger' };
  if (v.state === 'out') return { text: 'Out on the road', tone: 'muted' };
  if (v.here) return { text: impound ? 'Paid · ready' : 'In this garage', tone: 'success' };
  return { text: `At ${v.garageLabel ?? v.garage ?? 'another garage'}`, tone: 'muted' };
}

function GarageScreen({ data }: { data: GarageOpen }) {
  const impound = data.kind === 'impound';
  const [tab, setTab] = useState<'here' | 'all'>('here');
  const [search, setSearch] = useState('');
  const [method, setMethod] = useState<Method>(data.methods[0] ?? 'cash');
  const [busy, setBusy] = useState<number | null>(null);
  const [retry, setRetry] = useState<{ id: number; op: string } | null>(null);
  const [sharing, setSharing] = useState<GarageVehicle | null>(null);
  const [vehicles, setVehicles] = useState(data.vehicles);
  const { toast, say } = useToast();
  const close = useCallback(() => { if (sharing) setSharing(null); else void nui('close'); }, [sharing]);
  useEscape(true, close);

  const here = vehicles.filter((v) => v.here);
  const list = useMemo(() => {
    const q = search.trim().toLowerCase();
    return (tab === 'here' ? here : vehicles).filter((v) => !q || `${v.name} ${v.brand ?? ''} ${v.plate}`.toLowerCase().includes(q));
  }, [tab, here, vehicles, search]);

  const takeOut = async (v: GarageVehicle) => {
    if (busy) return;
    setBusy(v.id);
    const op = retry?.id === v.id ? retry.op : newOpId(); // a retried release reuses its operation id: never charged twice
    const res = await nui('takeOut', { ownedId: v.id, method, opId: op });
    setBusy(null);
    if (res.ok) return; // Lua closes the screen and shows the result
    if (res.code === 'PENDING' || res.code === 'TIMEOUT') setRetry({ id: v.id, op }); else setRetry(null);
    say('error', res.message ?? res.code ?? 'Could not take the vehicle out');
  };

  const balance = data.balances[method];

  return (
    <div className="vh-root">
      <header className="vh-header">
        <BrandHeader section={impound ? 'Impound' : 'Garage'} />
        <CloseHint onClose={close} />
      </header>
      <main className="vh-garage v-panel">
        <div className="vh-title-row">
          <div>
            <div className="vh-title">{data.title.toUpperCase()}</div>
            <div className="v-muted">{impound ? 'Pay the release fee to get your vehicle back.' : 'Take a vehicle out, or park one with the target option nearby.'}</div>
          </div>
          <Icon name={impound ? 'lock' : 'garage'} size="2rem" />
        </div>
        <div className="vh-filters">
          <Tabs tabs={[{ id: 'here', label: `${impound ? 'Impounded' : 'In this garage'} (${here.length})` }, { id: 'all', label: `All my vehicles (${vehicles.length})` }]}
            value={tab} onChange={setTab} />
          <div className="vh-search"><SearchBox value={search} onChange={setSearch} placeholder="Search name or plate…" /></div>
        </div>
        <div className="vh-list v-scroll">
          {list.length === 0 && <StateView kind="empty" message={tab === 'here' ? (impound ? 'None of your vehicles are impounded.' : 'No vehicles parked here.') : 'You do not own any vehicles yet.'} />}
          {list.map((v) => {
            const st = statusOf(v, impound);
            const fee = impound && v.state === 'impound' ? v.impoundFee : 0;
            const short = fee > balance;
            return (
              <div key={v.id} className={`vh-row${v.here ? '' : ' away'}`}>
                <VehicleImage className="vh-icon" model={v.model} base={data.imagePath} fallback="car" size="1.6rem" />
                <div className="vh-main">
                  <div className="vh-name">{v.name} {v.brand && <span className="v-muted">{v.brand}</span>}</div>
                  <div className="vh-meta">
                    <span className="vh-plate">{v.plate}</span>
                    <span className={`vh-status ${st.tone}`}>{st.text}</span>
                    {v.shared && <span className="vh-shared" title="Shared with you"><Icon name="user" size="0.8rem" /> Shared by {v.ownerName}</span>}
                    {!v.shared && (v.shareCount ?? 0) > 0 && <span className="vh-shared"><Icon name="user" size="0.8rem" /> Shared with {v.shareCount}</span>}
                    {v.state === 'impound' && v.impoundReason && <span className="v-muted">{REASONS[v.impoundReason] ?? v.impoundReason}</span>}
                  </div>
                </div>
                <div className="vh-bars">
                  <Bar label="Fuel" value={v.fuel} icon="fuel" />
                  <Bar label="Engine" value={v.engine} icon="engine" />
                  <Bar label="Body" value={v.body} icon="car" />
                </div>
                <div className="vh-action">
                  {v.here ? (
                    <button className="v-btn primary" disabled={busy !== null || short} title={short ? 'Not enough money' : undefined} onClick={() => void takeOut(v)}>
                      {busy === v.id ? 'Working…' : fee > 0 ? `PAY ${money(fee)}` : impound ? 'RELEASE' : 'TAKE OUT'}
                    </button>
                  ) : <span className="v-muted vh-hint">{v.state === 'out' ? 'Park it first' : v.state === 'impound' ? 'Collect at the impound lot' : 'Collect at its garage'}</span>}
                  {!impound && !v.shared && <button className="v-btn vh-sharebtn" onClick={() => setSharing(v)}>SHARE</button>}
                  {!impound && v.shared && <button className="v-btn vh-sharebtn" title="Give up access" onClick={async () => { const r = await nui('shareLeave', { ownedId: v.id }); if (r.ok) setVehicles((l) => l.filter((x) => x.id !== v.id)); say(r.ok ? 'success' : 'error', r.message ?? r.code ?? 'Done'); }}>LEAVE</button>}
                </div>
              </div>
            );
          })}
        </div>
        {impound && here.some((v) => v.state === 'impound' && v.impoundFee > 0) && (
          <div className="vh-pay">
            <div className="vh-methods" role="radiogroup">
              {(['cash', 'bank'] as Method[]).map((m) => (
                <RadioCard key={m} label={m === 'cash' ? 'Cash' : 'Bank'} active={method === m} disabled={!data.methods.includes(m) || busy !== null} onSelect={() => setMethod(m)} />
              ))}
            </div>
            <span className="v-muted">Available: {money(balance)}</span>
          </div>
        )}
      </main>
      {sharing && <SharePanel vehicle={sharing} onClose={() => setSharing(null)} onCount={(n) => setVehicles((l) => l.map((x) => (x.id === sharing.id ? { ...x, shareCount: n } : x)))} say={say} />}
      {toast && <div className={`v-toast-inline ${toast.kind}`} role="alert"><Icon name={toast.kind === 'error' ? 'alert' : 'check'} size="1rem" />{toast.text}</div>}
    </div>
  );
}

/** Who may use one of your vehicles: add the players standing next to you, take the access back. */
function SharePanel({ vehicle, onClose, onCount, say }: { vehicle: GarageVehicle; onClose: () => void; onCount: (n: number) => void; say: (k: 'error' | 'success', t: string) => void }) {
  const [data, setData] = useState<{ members: Share[]; nearby: Nearby[]; max: number } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(async () => {
    const r = await nui<{ members: Share[]; nearby: Nearby[]; max: number }>('shares', { ownedId: vehicle.id });
    if (r.ok && r.data) { setData(r.data); onCount(r.data.members.length); } else say('error', r.message ?? 'Could not load');
  }, [vehicle.id]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { void load(); }, [load]);
  const act = async (name: 'shareAdd' | 'shareRemove', target: number | string) => {
    setBusy(true);
    const r = await nui(name, { ownedId: vehicle.id, target });
    setBusy(false);
    say(r.ok ? 'success' : 'error', r.message ?? r.code ?? 'Done');
    await load();
  };
  return (
    <div className="v-dialog-backdrop" role="dialog" aria-modal="true" aria-label="Share this vehicle">
      <div className="v-panel vh-share">
        <div className="vh-title">SHARE {vehicle.name.toUpperCase()}</div>
        <p className="v-muted">People you share it with can take it out of any garage and park it again. You stay the owner: only you can sell it. You can take the access back at any time.</p>
        {!data ? <StateView kind="loading" message="Loading…" /> : (
          <>
            <div className="vh-sharehead">Has access ({data.members.length}/{data.max})</div>
            {data.members.length === 0 && <div className="v-muted">Nobody yet.</div>}
            {data.members.map((m) => <div key={m.citizenid} className="vh-sharerow"><span>{m.name}</span><button className="v-btn" disabled={busy} onClick={() => void act('shareRemove', m.citizenid)}>REMOVE</button></div>)}
            <div className="vh-sharehead">Standing next to you</div>
            {data.nearby.length === 0 && <div className="v-muted">Nobody close enough. Ask them to stand next to you.</div>}
            {data.nearby.map((p) => <div key={p.id} className="vh-sharerow"><span>{p.name}</span><button className="v-btn primary" disabled={busy || data.members.length >= data.max} onClick={() => void act('shareAdd', p.id)}>ADD</button></div>)}
          </>
        )}
        <div className="vh-confirm-row"><button className="v-btn" onClick={onClose}>Done</button></div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Dealership
// ---------------------------------------------------------------------------
const hours = (h: number) => (h % 24 === 0 ? `${h / 24} day${h / 24 === 1 ? '' : 's'}` : `${h} hours`);
const until = (sec: number) => (sec <= 0 ? 'due now' : sec < 3600 ? `in ${Math.ceil(sec / 60)} min` : sec < 86400 ? `in ${Math.round(sec / 3600)} h` : `in ${Math.round(sec / 86400)} d`);

function DealerScreen({ data }: { data: DealerOpen }) {
  const [category, setCategory] = useState('all');
  const [search, setSearch] = useState('');
  const [selected, setSelected] = useState<DealerVehicle | null>(null);
  const [method, setMethod] = useState<Method>(data.methods.includes('bank') ? 'bank' : data.methods[0] ?? 'cash');
  const [confirm, setConfirm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [retryOp, setRetryOp] = useState<string | null>(null);
  const [catalog, setCatalog] = useState(data.vehicles);
  const [pay, setPay] = useState<'full' | 'finance'>('full');
  const fin = data.finance;
  const [down, setDown] = useState(fin?.downPercents[1] ?? fin?.downPercents[0] ?? 20);
  const [terms, setTerms] = useState(fin?.terms[1] ?? fin?.terms[0] ?? 10);
  const [trade, setTrade] = useState<number | null>(null);
  const [quote, setQuote] = useState<Quote | null>(null);
  const [quoteErr, setQuoteErr] = useState<string | null>(null);
  const [balances, setBalances] = useState(data.balances);
  const [loans, setLoans] = useState<Loan[]>(data.loans ?? []);
  const [showLoans, setShowLoans] = useState(false);
  const { toast, say } = useToast();
  const close = useCallback(() => { if (showLoans) setShowLoans(false); else if (confirm) setConfirm(false); else void nui('close'); }, [confirm, showLoans]);
  useEscape(true, close);

  const cats = useMemo(() => [{ id: 'all', label: 'All' }, ...data.categories.filter((c) => catalog.some((v) => v.category === c.id))], [data.categories, catalog]);
  const list = useMemo(() => {
    const q = search.trim().toLowerCase();
    return catalog.filter((v) => (category === 'all' || v.category === category) && (!q || `${v.name} ${v.brand ?? ''}`.toLowerCase().includes(q)));
  }, [catalog, category, search]);
  const catLabel = (id: string) => data.categories.find((c) => c.id === id)?.label ?? id;
  const canFinance = !!fin && !!selected && selected.price >= fin.minPrice && loans.length < fin.maxLoans;
  const financing = pay === 'finance' && canFinance;
  const balance = balances[method];

  // The server works out the numbers; this only asks for them whenever the choice changes.
  useEffect(() => {
    if (!selected) { setQuote(null); return; }
    let live = true;
    const t = window.setTimeout(async () => {
      const r = await nui<Quote>('quote', { model: selected.model, tradeIn: trade ?? undefined, finance: financing ? { down, terms } : undefined });
      if (!live) return;
      if (r.ok && r.data) { setQuote(r.data); setQuoteErr(null); } else { setQuote(null); setQuoteErr(r.message ?? 'Could not price that'); }
    }, 150);
    return () => { live = false; window.clearTimeout(t); };
  }, [selected, trade, financing, down, terms]);

  const choose = (v: DealerVehicle) => { setSelected(v); setRetryOp(null); setPay('full'); };
  const tradeOf = (id: number | null): TradeIn | undefined => data.tradeIns?.find((t) => t.id === id);

  const buy = async () => {
    if (!selected || !quote || busy) return;
    setBusy(true);
    const opId = retryOp ?? newOpId();
    const res = await nui<{ price?: number; dueNow?: number }>('purchase', { model: selected.model, method, opId, expectedPrice: selected.price, expectedDue: quote.dueNow, tradeIn: trade ?? undefined, finance: financing ? { down, terms } : undefined });
    setBusy(false);
    if (res.ok) return; // Lua closes the screen and announces delivery
    if (res.code === 'PENDING' || res.code === 'TIMEOUT') { setRetryOp(opId); say('error', res.message ?? 'Payment is being verified. Press Buy again.'); return; }
    setRetryOp(null);
    setConfirm(false);
    if (res.code === 'PRICE_CHANGED' && res.data?.price) {
      const price = res.data.price;
      setCatalog((c) => c.map((v) => (v.model === selected.model ? { ...v, price } : v)));
      setSelected({ ...selected, price });
    }
    say('error', res.message ?? res.code ?? 'Purchase failed');
  };

  const testDrive = async () => {
    if (!selected || busy) return;
    setBusy(true);
    const r = await nui('testDrive', { model: selected.model });
    setBusy(false);
    if (!r.ok) say('error', r.message ?? r.code ?? 'Could not start a test drive');
  };

  const dueNow = quote?.dueNow ?? selected?.price ?? 0;
  const short = balance < dueNow;

  return (
    <div className="vh-root">
      <header className="vh-header">
        <BrandHeader section="Dealership" />
        <CloseHint onClose={close} />
      </header>
      <main className="vh-dealer">
        <section className="vh-catalog v-panel">
          <div className="vh-title-row">
            <div>
              <div className="vh-title">{data.title.toUpperCase()}</div>
              <div className="v-muted">{data.subtitle}</div>
            </div>
            {fin && <button className="v-btn" onClick={() => setShowLoans(true)}>MY LOANS{loans.length > 0 ? ` (${loans.length})` : ''}</button>}
          </div>
          <div className="vh-filters">
            <Tabs tabs={cats} value={category} onChange={setCategory} />
            <div className="vh-search"><SearchBox value={search} onChange={setSearch} placeholder="Search vehicles…" /></div>
          </div>
          <div className="vh-grid v-scroll">
            {list.length === 0 && <StateView kind="empty" message="No vehicles match." />}
            {list.map((v) => (
              <button key={v.model} className={`vh-card${selected?.model === v.model ? ' on' : ''}`} onClick={() => choose(v)}>
                <VehicleImage className="vh-card-icon" model={v.model} base={data.imagePath} fallback={v.category === 'motorcycles' ? 'bolt' : 'car'} size="2.2rem" />
                <div className="vh-card-name">{v.name}</div>
                <div className="v-muted vh-card-brand">{[v.brand, catLabel(v.category)].filter(Boolean).join(' · ')}</div>
                <div className="vh-card-price">{money(v.price)}</div>
              </button>
            ))}
          </div>
        </section>
        <aside className="vh-detail v-panel v-scroll">
          {!selected ? (
            <div className="vh-detail-empty"><Icon name="tag" size="2rem" /><span className="v-muted">Choose a vehicle to see the price, try it out and buy it.</span></div>
          ) : (
            <>
              <div className="vh-title">{selected.name.toUpperCase()}</div>
              <div className="v-muted">{[selected.brand, catLabel(selected.category)].filter(Boolean).join(' · ')}</div>
              <VehicleImage className="vh-detail-hero" model={selected.model} base={data.imagePath} fallback={selected.category === 'motorcycles' ? 'bolt' : 'car'} size="5rem" />
              {data.testDrive && <button className="v-btn block vh-test" disabled={busy} onClick={() => void testDrive()}><Icon name="car" size="1rem" /> TEST DRIVE · {Math.round(data.testDrive.seconds / 60)} MIN</button>}

              {fin && (
                <div className="vh-paymode" role="radiogroup" aria-label="How to pay">
                  <button role="radio" aria-checked={pay === 'full'} className={pay === 'full' ? 'on' : ''} onClick={() => setPay('full')}>Pay in full</button>
                  <button role="radio" aria-checked={pay === 'finance'} className={pay === 'finance' ? 'on' : ''} disabled={!canFinance} title={canFinance ? undefined : selected.price < fin.minPrice ? `Cars from ${money(fin.minPrice)} can be financed` : 'You have the most loans open'} onClick={() => setPay('finance')}>Finance</button>
                </div>
              )}
              {financing && fin && (
                <div className="vh-fin">
                  <div className="vh-finrow"><span>Down payment</span><div className="vh-chips">{fin.downPercents.map((p) => <button key={p} className={down === p ? 'on' : ''} onClick={() => setDown(p)}>{p}%</button>)}</div></div>
                  <div className="vh-finrow"><span>Payments</span><div className="vh-chips">{fin.terms.map((t) => <button key={t} className={terms === t ? 'on' : ''} onClick={() => setTerms(t)}>{t}</button>)}</div></div>
                </div>
              )}

              {!!data.tradeIns?.length && (
                <label className="vh-trade">
                  <span>Trade in a vehicle</span>
                  <select value={trade ?? ''} onChange={(e) => setTrade(e.target.value ? Number(e.target.value) : null)}>
                    <option value="">No trade-in</option>
                    {data.tradeIns.map((t) => <option key={t.id} value={t.id}>{t.name} · {t.plate} · {money(t.value)}</option>)}
                  </select>
                  {trade !== null && tradeOf(trade) && <em>Worth {money(tradeOf(trade)!.value)} ({tradeOf(trade)!.condition}% condition). It is handed in when you buy.</em>}
                </label>
              )}

              <div className="vh-sum">
                <div><span>Price</span><span>{money(selected.price)}</span></div>
                {quote && quote.trade > 0 && <div className="good"><span>Trade-in credit</span><span>−{money(quote.trade)}</span></div>}
                {quote && financing && quote.financed > 0 && <>
                  <div><span>Financed</span><span>{money(quote.financed)}</span></div>
                  <div><span>Interest</span><span>{money(quote.interest ?? 0)}</span></div>
                  <div><span>{quote.terms} payments of</span><span>{money(quote.payment ?? 0)}</span></div>
                  <div className="v-muted vh-fine"><span>One every {hours(quote.intervalHours ?? 24)}, from your bank. Miss {fin?.maxMissed} in a row and it is repossessed.</span></div>
                </>}
                <div className="due"><span>{financing ? 'Due now' : 'Total'}</span><span>{money(dueNow)}</span></div>
              </div>
              {quoteErr && <div className="vh-quoteerr">{quoteErr}</div>}
              <div className="vh-methods" role="radiogroup">
                {(['cash', 'bank'] as Method[]).map((m) => (
                  <RadioCard key={m} label={m === 'cash' ? 'Cash' : 'Bank'} active={method === m} disabled={!data.methods.includes(m) || busy} onSelect={() => setMethod(m)} />
                ))}
              </div>
              <div className={`v-muted vh-available${short ? ' short' : ''}`}>
                {short ? 'Not enough money · ' : ''}Available: {money(balance)}
              </div>
              <button className="v-btn primary block vh-buy" disabled={busy || short || !quote} onClick={() => setConfirm(true)}>{financing ? 'FINANCE' : 'BUY'}</button>
            </>
          )}
        </aside>
      </main>
      {confirm && selected && quote && (
        <div className="v-dialog-backdrop" role="dialog" aria-modal="true" aria-label="Confirm purchase">
          <div className="v-panel vh-confirm">
            <div className="vh-title">CONFIRM PURCHASE</div>
            <p>Buy the <strong>{[selected.brand, selected.name].filter(Boolean).join(' ')}</strong> for <strong>{money(selected.price)}</strong>
              {quote.trade > 0 && <>, trading in your <strong>{tradeOf(trade)?.name}</strong> for <strong>{money(quote.trade)}</strong></>}
              {financing && quote.financed > 0 && <>, financed over <strong>{quote.terms} payments of {money(quote.payment ?? 0)}</strong> (one every {hours(quote.intervalHours ?? 24)})</>}
              ? You pay <strong>{money(quote.dueNow)}</strong> now from your {method === 'bank' ? 'bank account' : 'cash'}.</p>
            <div className="vh-confirm-row">
              <button className="v-btn" disabled={busy} onClick={() => setConfirm(false)}>Cancel</button>
              <button className="v-btn primary" disabled={busy} autoFocus onClick={() => void buy()}>{busy ? 'Processing…' : `Pay ${money(quote.dueNow)}`}</button>
            </div>
          </div>
        </div>
      )}
      {showLoans && <LoansPanel loans={loans} balances={balances} methods={data.methods} onClose={() => setShowLoans(false)} onChange={(l, b) => { setLoans(l); setBalances(b); }} say={say} />}
      {toast && <div className={`v-toast-inline ${toast.kind}`} role="alert"><Icon name={toast.kind === 'error' ? 'alert' : 'check'} size="1rem" />{toast.text}</div>}
    </div>
  );
}

function LoansPanel({ loans, balances, methods, onClose, onChange, say }: { loans: Loan[]; balances: { cash: number; bank: number }; methods: Method[]; onClose: () => void; onChange: (l: Loan[], b: { cash: number; bank: number }) => void; say: (k: 'error' | 'success', t: string) => void }) {
  const [method, setMethod] = useState<Method>(methods.includes('bank') ? 'bank' : methods[0] ?? 'cash');
  const [amount, setAmount] = useState<Record<number, string>>({});
  const [busy, setBusy] = useState<number | null>(null);
  const pay = async (l: Loan, value: number | 'all') => {
    setBusy(l.id);
    const r = await nui<{ loans: Loan[]; balances: { cash: number; bank: number } }>('loanPay', { id: l.id, amount: value, method, opId: newOpId() });
    setBusy(null);
    say(r.ok ? 'success' : 'error', r.message ?? r.code ?? 'Done');
    if (r.ok && r.data) { onChange(r.data.loans, r.data.balances); setAmount((a) => ({ ...a, [l.id]: '' })); }
  };
  return (
    <div className="v-dialog-backdrop" role="dialog" aria-modal="true" aria-label="My loans">
      <div className="v-panel vh-loans">
        <div className="vh-title">MY LOANS</div>
        {loans.length === 0 && <div className="v-muted">You have no open loans.</div>}
        {loans.map((l) => {
          const n = Number(amount[l.id] ?? 0);
          return (
            <div key={l.id} className="vh-loan">
              <div className="vh-loanhead"><strong>{l.name}</strong><span className="vh-plate">{l.plate}</span></div>
              <div className="vh-loanbar"><span style={{ width: `${Math.min(100, ((l.total - l.balance) / l.total) * 100)}%` }} /></div>
              <div className="vh-loanmeta">
                <span>Left to pay <b>{money(l.balance)}</b></span>
                <span>{l.paymentsLeft} payment{l.paymentsLeft === 1 ? '' : 's'} of {money(l.payment)}</span>
                <span className={l.missed > 0 ? 'late' : ''}>Next {until(l.inSeconds)}{l.missed > 0 ? ` · ${l.missed} of ${l.maxMissed} missed` : ''}</span>
              </div>
              <div className="vh-loanpay">
                <input type="number" min={1} max={l.balance} placeholder="Amount" value={amount[l.id] ?? ''} onChange={(e) => setAmount((a) => ({ ...a, [l.id]: e.target.value }))} aria-label="Amount to pay" />
                <button className="v-btn" disabled={busy !== null || !(n >= 1 && n <= l.balance) || balances[method] < n} onClick={() => void pay(l, n)}>PAY</button>
                <button className="v-btn primary" disabled={busy !== null || balances[method] < l.balance} title={balances[method] < l.balance ? 'Not enough money' : undefined} onClick={() => void pay(l, 'all')}>PAY OFF {money(l.balance)}</button>
              </div>
            </div>
          );
        })}
        <div className="vh-methods" role="radiogroup">
          {(['cash', 'bank'] as Method[]).map((m) => <RadioCard key={m} label={m === 'cash' ? 'Cash' : 'Bank'} active={method === m} disabled={!methods.includes(m)} onSelect={() => setMethod(m)} />)}
        </div>
        <div className="v-muted">Available: {money(balances[method])}. Payments are taken from your bank on their own; a miss is retried, and too many repossess the car.</div>
        <div className="vh-confirm-row"><button className="v-btn" onClick={onClose}>Close</button></div>
      </div>
    </div>
  );
}
