-- NLM Betting: markeder med flere alternativer (flervalg)
-- Kjøres ÉN gang i Supabase: SQL Editor → New query → lim inn hele fila → Run.
-- Trygg å kjøre på nytt. Ja/Nei-markedene som finnes, virker som før.
--
-- Hvert alternativ har sin egen pris (sannsynlighet). Den som lager markedet setter startodds;
-- etterpå flytter oddsen seg når folk satser, med samme markedsmaker (LMSR) som Ja/Nei-markedene.
-- En andel i alternativet som vinner betaler 1 poeng.

-- ---------- Tabeller ----------
alter table public.markets add column if not exists kind text not null default 'yn';
alter table public.markets drop constraint if exists markets_kind_check;
alter table public.markets add constraint markets_kind_check check (kind in ('yn','multi'));
alter table public.markets add column if not exists win_option smallint;

create table if not exists public.market_options (
  market_id uuid not null references public.markets on delete cascade,
  idx smallint not null check (idx between 0 and 9),
  label text not null check (char_length(label) between 1 and 60),
  p0 double precision not null check (p0 > 0 and p0 < 1),
  q double precision not null,
  primary key (market_id, idx)
);
alter table public.trades add column if not exists opt smallint;

alter table public.market_options enable row level security;
drop policy if exists "les" on public.market_options;
create policy "les" on public.market_options for select using (true);
grant select on public.market_options to anon, authenticated;

-- ---------- Hjelpere ----------
-- LMSR-kostnad for mange alternativer: b * ln(sum(exp(q_i / b)))
create or replace function nlm_private.lmsr_cost_n(qs double precision[], b double precision)
returns double precision language sql immutable as $$
  with v as (select x / b as z from unnest(qs) x), mx as (select max(z) as m from v)
  select b * (mx.m + ln(sum(exp(v.z - mx.m)))) from v, mx group by mx.m $$;

create or replace function nlm_private.option_price(p_market uuid, p_idx smallint, b double precision)
returns double precision language sql stable as $$
  with mx as (select max(q / b) as m from public.market_options where market_id = p_market)
  select exp(o.q / b - mx.m) / (select sum(exp(q / b - mx.m)) from public.market_options where market_id = p_market)
  from public.market_options o, mx where o.market_id = p_market and o.idx = p_idx $$;

-- Saldo: gevinst betales for riktig side (Ja/Nei) eller riktig alternativ (flervalg)
create or replace function nlm_private.balance(pid uuid) returns double precision language sql stable as $$
  select nlm_private.start_points()
    + coalesce((select sum(points) from public.awards where player_id = pid), 0)
    - coalesce((select sum(t.cost) from public.trades t join public.markets m on m.id = t.market_id
                where t.player_id = pid and m.status <> 'void'), 0)
    + coalesce((select sum(t.shares) from public.trades t join public.markets m on m.id = t.market_id
                where t.player_id = pid and m.status = 'resolved'
                  and case when m.kind = 'multi' then t.opt = m.win_option else t.side = m.outcome end), 0) $$;

-- ---------- Ja/Nei: stopp handel i flervalgsmarkeder ----------
create or replace function public.nlm_buy(p_token text, p_market uuid, p_side text, p_amount double precision) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets; a double precision; own double precision; oth double precision; sh double precision; np double precision;
begin
  if p_side not in ('Y','N') then raise exception 'Ugyldig side'; end if;
  if not (p_amount > 0) then raise exception 'Skriv inn et beløp'; end if;
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.kind <> 'yn' or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
  if p_amount > nlm_private.balance(pid) + 1e-9 then raise exception 'Du har ikke nok poeng'; end if;
  a := (nlm_private.lmsr_cost(m.q_yes, m.q_no, m.b) + p_amount) / m.b;
  if p_side = 'Y' then own := m.q_yes; oth := m.q_no; else own := m.q_no; oth := m.q_yes; end if;
  sh := m.b * (a + ln(1 - exp(oth / m.b - a))) - own;
  if p_side = 'Y' then m.q_yes := m.q_yes + sh; else m.q_no := m.q_no + sh; end if;
  np := 1 / (1 + exp((m.q_no - m.q_yes) / m.b));
  update public.markets set q_yes = m.q_yes, q_no = m.q_no where id = m.id;
  insert into public.trades(market_id, player_id, side, shares, cost, price_after) values (m.id, pid, p_side, sh, p_amount, np);
  return json_build_object('shares', sh, 'price', np);
end $$;

create or replace function public.nlm_sell(p_token text, p_market uuid, p_side text, p_shares double precision) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets; held double precision; val double precision; np double precision; c0 double precision;
begin
  if p_side not in ('Y','N') then raise exception 'Ugyldig side'; end if;
  if not (p_shares > 0) then raise exception 'Skriv inn antall andeler'; end if;
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.kind <> 'yn' or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
  select coalesce(sum(shares), 0) into held from public.trades where market_id = m.id and player_id = pid and side = p_side;
  if p_shares > held + 1e-9 then raise exception 'Du har ikke så mange andeler'; end if;
  c0 := nlm_private.lmsr_cost(m.q_yes, m.q_no, m.b);
  if p_side = 'Y' then m.q_yes := m.q_yes - p_shares; else m.q_no := m.q_no - p_shares; end if;
  val := c0 - nlm_private.lmsr_cost(m.q_yes, m.q_no, m.b);
  np := 1 / (1 + exp((m.q_no - m.q_yes) / m.b));
  update public.markets set q_yes = m.q_yes, q_no = m.q_no where id = m.id;
  insert into public.trades(market_id, player_id, side, shares, cost, price_after) values (m.id, pid, p_side, -p_shares, -val, np);
  return json_build_object('value', val, 'price', np);
end $$;

-- p_outcome: 'Y' / 'N' avgjør Ja/Nei, 'V' annullerer, 'O' gjenåpner (begge typer). Skaperen eller juryen.
create or replace function public.nlm_resolve_market(p_token text, p_market uuid, p_outcome text) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets;
begin
  select * into m from public.markets where id = p_market for update;
  if m.id is null then raise exception 'Fant ikke markedet'; end if;
  if m.creator is distinct from pid and not nlm_private.is_jury(pid) then raise exception 'Bare den som lagde markedet eller juryen kan avgjøre det'; end if;
  if m.kind = 'multi' and p_outcome in ('Y','N') then raise exception 'Velg hvilket alternativ som vant'; end if;
  update public.markets set
    status = case p_outcome when 'V' then 'void' when 'O' then 'open' else 'resolved' end,
    outcome = case when p_outcome in ('Y','N') then p_outcome end,
    win_option = null
  where id = m.id and p_outcome in ('Y','N','V','O');
end $$;

-- ---------- Flervalg ----------
-- p_labels og p_odds har like mange elementer (2–10). Odds er desimalodds, f.eks. 1.5, 3, 6.
-- Oddsen gjøres om til sannsynligheter som summerer til 100 %.
create or replace function public.nlm_create_multi(p_token text, p_question text, p_description text, p_closes date,
  p_labels text[], p_odds numeric[], p_b numeric) returns uuid
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); mid uuid; n int := coalesce(array_length(p_labels, 1), 0);
  bb numeric := least(10000, greatest(10, coalesce(p_b, 100))); tot double precision := 0; i int; o numeric; lab text; p double precision;
begin
  if n < 2 or n > 10 then raise exception 'Et marked må ha mellom 2 og 10 alternativer'; end if;
  if coalesce(array_length(p_odds, 1), 0) <> n then raise exception 'Hvert alternativ må ha odds'; end if;
  for i in 1..n loop
    lab := btrim(coalesce(p_labels[i], ''));
    if char_length(lab) not between 1 and 60 then raise exception 'Alternativ % mangler navn (maks 60 tegn)', i; end if;
    o := p_odds[i];
    if o is null or o < 1.01 or o > 1000 then raise exception 'Odds må være mellom 1,01 og 1000'; end if;
    tot := tot + 1 / o;
  end loop;
  if (select count(distinct lower(btrim(x))) from unnest(p_labels) x) <> n then raise exception 'To alternativer har samme navn'; end if;
  insert into public.markets(question, description, closes, b, kind, creator)
  values (btrim(p_question), coalesce(btrim(p_description), ''), p_closes, bb, 'multi', pid)
  returning id into mid;
  for i in 1..n loop
    p := (1 / p_odds[i]::double precision) / tot;
    insert into public.market_options(market_id, idx, label, p0, q) values (mid, i - 1, btrim(p_labels[i]), p, bb * ln(p));
  end loop;
  return mid;
end $$;

create or replace function public.nlm_buy_option(p_token text, p_market uuid, p_option integer, p_amount double precision) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets; qs double precision[]; own double precision; a double precision; rest double precision; sh double precision; np double precision;
begin
  if not (p_amount > 0) then raise exception 'Skriv inn et beløp'; end if;
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.kind <> 'multi' or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
  select q into own from public.market_options where market_id = m.id and idx = p_option;
  if own is null then raise exception 'Ugyldig alternativ'; end if;
  if p_amount > nlm_private.balance(pid) + 1e-9 then raise exception 'Du har ikke nok poeng'; end if;
  select array_agg(q order by idx) into qs from public.market_options where market_id = m.id;
  a := (nlm_private.lmsr_cost_n(qs, m.b) + p_amount) / m.b;
  select coalesce(sum(exp(q / m.b - a)), 0) into rest from public.market_options where market_id = m.id and idx <> p_option;
  sh := m.b * (a + ln(1 - rest)) - own;
  update public.market_options set q = q + sh where market_id = m.id and idx = p_option;
  np := nlm_private.option_price(m.id, p_option::smallint, m.b);
  insert into public.trades(market_id, player_id, side, opt, shares, cost, price_after) values (m.id, pid, 'Y', p_option, sh, p_amount, np);
  return json_build_object('shares', sh, 'price', np);
end $$;

create or replace function public.nlm_sell_option(p_token text, p_market uuid, p_option integer, p_shares double precision) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets; held double precision; c0 double precision; qs double precision[]; val double precision; np double precision;
begin
  if not (p_shares > 0) then raise exception 'Skriv inn antall andeler'; end if;
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.kind <> 'multi' or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
  if not exists (select 1 from public.market_options where market_id = m.id and idx = p_option) then raise exception 'Ugyldig alternativ'; end if;
  select coalesce(sum(shares), 0) into held from public.trades where market_id = m.id and player_id = pid and opt = p_option;
  if p_shares > held + 1e-9 then raise exception 'Du har ikke så mange andeler'; end if;
  select array_agg(q order by idx) into qs from public.market_options where market_id = m.id;
  c0 := nlm_private.lmsr_cost_n(qs, m.b);
  update public.market_options set q = q - p_shares where market_id = m.id and idx = p_option;
  select array_agg(q order by idx) into qs from public.market_options where market_id = m.id;
  val := c0 - nlm_private.lmsr_cost_n(qs, m.b);
  np := nlm_private.option_price(m.id, p_option::smallint, m.b);
  insert into public.trades(market_id, player_id, side, opt, shares, cost, price_after) values (m.id, pid, 'Y', p_option, -p_shares, -val, np);
  return json_build_object('value', val, 'price', np);
end $$;

-- Avgjør et flervalgsmarked: p_option er alternativet som vant. Skaperen eller juryen.
create or replace function public.nlm_resolve_option(p_token text, p_market uuid, p_option integer) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets;
begin
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.kind <> 'multi' then raise exception 'Fant ikke markedet'; end if;
  if m.creator is distinct from pid and not nlm_private.is_jury(pid) then raise exception 'Bare den som lagde markedet eller juryen kan avgjøre det'; end if;
  if not exists (select 1 from public.market_options where market_id = m.id and idx = p_option) then raise exception 'Ugyldig alternativ'; end if;
  update public.markets set status = 'resolved', outcome = null, win_option = p_option where id = m.id;
end $$;

-- ---------- Tilganger ----------
revoke all on all functions in schema nlm_private from public, anon, authenticated;
do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'nlm\_%' loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $$;

notify pgrst, 'reload schema';
