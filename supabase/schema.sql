-- NLM: felles brukere, highscore og NLM Betting
-- Kjør hele filen én gang i Supabase: SQL Editor → New query → lim inn → Run.
-- Alt skrives via funksjonene nederst. Tabellene kan bare leses fra nettsiden.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists nlm_private;
revoke all on schema nlm_private from public;

-- ---------- Brukere ----------
create table if not exists public.players (
  id uuid primary key default gen_random_uuid(),
  username text not null check (char_length(username) between 2 and 24 and username ~ '^[A-Za-z0-9ÆØÅæøå_. -]+$'),
  created_at timestamptz not null default now()
);
create unique index if not exists players_username_lower on public.players (lower(username));

create table if not exists nlm_private.passwords (
  player_id uuid primary key references public.players on delete cascade,
  hash text not null
);
create table if not exists nlm_private.sessions (
  token text primary key,
  player_id uuid not null references public.players on delete cascade,
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now()
);
create table if not exists public.jury (
  player_id uuid primary key references public.players on delete cascade
);

-- ---------- Highscore for alle spill ----------
create table if not exists public.scores (
  id bigserial primary key,
  player_id uuid not null references public.players on delete cascade,
  game text not null check (game ~ '^[a-z0-9-]{1,40}$'),
  score numeric not null,
  created_at timestamptz not null default now()
);
create index if not exists scores_game_score on public.scores (game, score desc);

-- ---------- NLM Betting ----------
create table if not exists public.markets (
  id uuid primary key default gen_random_uuid(),
  question text not null check (char_length(question) between 3 and 140),
  description text not null default '' check (char_length(description) <= 500),
  closes date,
  p0 numeric not null default 50 check (p0 between 1 and 99),
  b numeric not null default 100 check (b between 10 and 10000),
  q_yes double precision not null default 0,
  q_no double precision not null default 0,
  status text not null default 'open' check (status in ('open','resolved','void')),
  outcome text check (outcome in ('Y','N')),
  creator uuid references public.players on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.trades (
  id bigserial primary key,
  market_id uuid not null references public.markets on delete cascade,
  player_id uuid not null references public.players on delete cascade,
  side text not null check (side in ('Y','N')),
  shares double precision not null,
  cost double precision not null,
  price_after double precision not null,
  created_at timestamptz not null default now()
);
create index if not exists trades_market on public.trades (market_id);
create index if not exists trades_player on public.trades (player_id);
create table if not exists public.awards (
  id bigserial primary key,
  player_id uuid not null references public.players on delete cascade,
  points integer not null check (points <> 0),
  reason text not null check (char_length(reason) between 1 and 80),
  given_by uuid references public.players on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.claims (
  id bigserial primary key,
  player_id uuid not null references public.players on delete cascade,
  reason text not null check (char_length(reason) between 1 and 80),
  points integer not null check (points between 1 and 10000),
  created_at timestamptz not null default now()
);

-- Alle kan lese, ingen kan skrive direkte
do $$ declare t text; begin
  foreach t in array array['players','jury','scores','markets','trades','awards','claims'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "les" on public.%I', t);
    execute format('create policy "les" on public.%I for select using (true)', t);
  end loop;
end $$;

-- ---------- Hjelpere ----------
create or replace function nlm_private.start_points() returns numeric language sql immutable as $$ select 1000::numeric $$;

create or replace function nlm_private.who(p_token text) returns uuid
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid;
begin
  update nlm_private.sessions set last_seen = now() where token = p_token returning player_id into pid;
  if pid is null then raise exception 'Du er ikke logget inn' using errcode = '28000'; end if;
  return pid;
end $$;

create or replace function nlm_private.is_jury(pid uuid) returns boolean language sql stable as $$
  select exists (select 1 from public.jury where player_id = pid) $$;

create or replace function nlm_private.new_session(pid uuid) returns json
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare tok text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  insert into nlm_private.sessions(token, player_id) values (tok, pid);
  return json_build_object('token', tok, 'id', pid,
    'username', (select username from public.players where id = pid),
    'jury', nlm_private.is_jury(pid));
end $$;

create or replace function nlm_private.balance(pid uuid) returns double precision language sql stable as $$
  select nlm_private.start_points()
    + coalesce((select sum(points) from public.awards where player_id = pid), 0)
    - coalesce((select sum(t.cost) from public.trades t join public.markets m on m.id = t.market_id
                where t.player_id = pid and m.status <> 'void'), 0)
    + coalesce((select sum(t.shares) from public.trades t join public.markets m on m.id = t.market_id
                where t.player_id = pid and m.status = 'resolved' and t.side = m.outcome), 0) $$;

create or replace function nlm_private.lmsr_cost(y double precision, n double precision, b double precision)
returns double precision language sql immutable as $$
  select b * (greatest(y, n) / b + ln(exp(y / b - greatest(y, n) / b) + exp(n / b - greatest(y, n) / b))) $$;

-- ---------- Konto ----------
create or replace function public.nlm_register(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare pid uuid; u text := btrim(p_username);
begin
  if char_length(coalesce(p_password, '')) < 4 then raise exception 'Passordet må ha minst 4 tegn'; end if;
  if exists (select 1 from public.players where lower(username) = lower(u)) then raise exception 'Brukernavnet er tatt'; end if;
  insert into public.players(username) values (u) returning id into pid;
  insert into nlm_private.passwords values (pid, extensions.crypt(p_password, extensions.gen_salt('bf')));
  if not exists (select 1 from public.jury) then insert into public.jury values (pid); end if; -- første bruker blir jury
  return nlm_private.new_session(pid);
end $$;

create or replace function public.nlm_login(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare pid uuid; h text;
begin
  select p.id, pw.hash into pid, h from public.players p join nlm_private.passwords pw on pw.player_id = p.id
   where lower(p.username) = lower(btrim(p_username));
  if pid is null or h <> extensions.crypt(p_password, h) then
    perform pg_sleep(0.5);
    raise exception 'Feil brukernavn eller passord';
  end if;
  return nlm_private.new_session(pid);
end $$;

create or replace function public.nlm_logout(p_token text) returns void
language sql security definer set search_path = public, nlm_private as $$
  delete from nlm_private.sessions where token = p_token $$;

create or replace function public.nlm_me(p_token text) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  return json_build_object('id', pid, 'username', (select username from public.players where id = pid), 'jury', nlm_private.is_jury(pid));
end $$;

create or replace function public.nlm_change_password(p_token text, p_old text, p_new text) returns void
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare pid uuid := nlm_private.who(p_token); h text;
begin
  select hash into h from nlm_private.passwords where player_id = pid;
  if h <> extensions.crypt(p_old, h) then raise exception 'Feil passord'; end if;
  if char_length(coalesce(p_new, '')) < 4 then raise exception 'Passordet må ha minst 4 tegn'; end if;
  update nlm_private.passwords set hash = extensions.crypt(p_new, extensions.gen_salt('bf')) where player_id = pid;
  delete from nlm_private.sessions where player_id = pid and token <> p_token;
end $$;

-- Juryen kan sette nytt passord for en som har glemt det
create or replace function public.nlm_reset_password(p_token text, p_player uuid, p_new text) returns void
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if not nlm_private.is_jury(pid) then raise exception 'Bare juryen kan gjøre dette'; end if;
  if char_length(coalesce(p_new, '')) < 4 then raise exception 'Passordet må ha minst 4 tegn'; end if;
  update nlm_private.passwords set hash = extensions.crypt(p_new, extensions.gen_salt('bf')) where player_id = p_player;
  delete from nlm_private.sessions where player_id = p_player;
end $$;

create or replace function public.nlm_set_jury(p_token text, p_player uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if not nlm_private.is_jury(pid) then raise exception 'Bare juryen kan gjøre dette'; end if;
  if p_on then insert into public.jury values (p_player) on conflict do nothing;
  else
    if p_player = pid and (select count(*) from public.jury) = 1 then raise exception 'Juryen må ha minst ett medlem'; end if;
    delete from public.jury where player_id = p_player;
  end if;
end $$;

-- ---------- Highscore ----------
create or replace function public.nlm_submit_score(p_token text, p_game text, p_score numeric) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if (select count(*) from public.scores where player_id = pid and created_at > now() - interval '1 minute') >= 30 then
    raise exception 'For mange resultater på kort tid'; end if;
  insert into public.scores(player_id, game, score) values (pid, lower(p_game), p_score);
end $$;

create or replace view public.highscores with (security_invoker = true) as
  select distinct on (s.game, s.player_id) s.game, s.player_id, p.username, s.score, s.created_at
  from public.scores s join public.players p on p.id = s.player_id
  order by s.game, s.player_id, s.score desc, s.created_at;

-- ---------- Betting ----------
create or replace function public.nlm_create_market(p_token text, p_question text, p_description text, p_closes date, p_p0 numeric, p_b numeric) returns uuid
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); mid uuid; p numeric := least(99, greatest(1, coalesce(p_p0, 50))); bb numeric := least(10000, greatest(10, coalesce(p_b, 100)));
begin
  insert into public.markets(question, description, closes, p0, b, q_yes, creator)
  values (btrim(p_question), coalesce(btrim(p_description), ''), p_closes, p, bb, bb * ln(p / (100 - p)), pid)
  returning id into mid;
  return mid;
end $$;

create or replace function public.nlm_buy(p_token text, p_market uuid, p_side text, p_amount double precision) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets; a double precision; own double precision; oth double precision; sh double precision; np double precision;
begin
  if p_side not in ('Y','N') then raise exception 'Ugyldig side'; end if;
  if not (p_amount > 0) then raise exception 'Skriv inn et beløp'; end if;
  select * into m from public.markets where id = p_market for update;
  if m.id is null or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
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
  if m.id is null or m.status <> 'open' or (m.closes is not null and m.closes < current_date) then raise exception 'Markedet er stengt'; end if;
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

-- p_outcome: 'Y' / 'N' avgjør, 'V' annullerer, 'O' gjenåpner. Skaperen eller juryen.
create or replace function public.nlm_resolve_market(p_token text, p_market uuid, p_outcome text) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); m public.markets;
begin
  select * into m from public.markets where id = p_market for update;
  if m.id is null then raise exception 'Fant ikke markedet'; end if;
  if m.creator is distinct from pid and not nlm_private.is_jury(pid) then raise exception 'Bare den som lagde markedet eller juryen kan avgjøre det'; end if;
  update public.markets set
    status = case p_outcome when 'V' then 'void' when 'O' then 'open' else 'resolved' end,
    outcome = case when p_outcome in ('Y','N') then p_outcome end
  where id = m.id and p_outcome in ('Y','N','V','O');
end $$;

create or replace function public.nlm_delete_market(p_token text, p_market uuid) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if not nlm_private.is_jury(pid) then raise exception 'Bare juryen kan slette markeder'; end if;
  delete from public.markets where id = p_market;
end $$;

-- ---------- Jury og poeng ----------
create or replace function public.nlm_give_award(p_token text, p_player uuid, p_points integer, p_reason text) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if not nlm_private.is_jury(pid) then raise exception 'Bare juryen kan gi poeng'; end if;
  insert into public.awards(player_id, points, reason, given_by) values (p_player, p_points, btrim(p_reason), pid);
end $$;

create or replace function public.nlm_submit_claim(p_token text, p_reason text, p_points integer) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if (select count(*) from public.claims where player_id = pid) >= 10 then raise exception 'Du har allerede mange innsendte krav som venter'; end if;
  insert into public.claims(player_id, reason, points) values (pid, btrim(p_reason), p_points);
end $$;

create or replace function public.nlm_decide_claim(p_token text, p_claim bigint, p_approve boolean) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token); c public.claims;
begin
  select * into c from public.claims where id = p_claim for update;
  if c.id is null then return; end if;
  if not nlm_private.is_jury(pid) and not (c.player_id = pid and not p_approve) then raise exception 'Bare juryen kan godkjenne'; end if;
  if p_approve then insert into public.awards(player_id, points, reason, given_by) values (c.player_id, c.points, c.reason, pid); end if;
  delete from public.claims where id = c.id;
end $$;

-- ---------- Tilganger ----------
revoke all on all functions in schema nlm_private from public, anon, authenticated;
revoke all on all tables in schema nlm_private from public, anon, authenticated;
do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'nlm\_%' loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $$;
grant select on public.players, public.jury, public.scores, public.markets, public.trades, public.awards, public.claims, public.highscores to anon, authenticated;

-- Be API-et lese inn de nye funksjonene med en gang
notify pgrst, 'reload schema';

-- ---------- Besøksstatistikk og brukerliste for juryen (samme som besok.sql) ----------
create table if not exists nlm_private.visits (
  id bigserial primary key,
  path text not null,
  visitor text not null,
  ref text,
  created_at timestamptz not null default now()
);
-- Besøk kobles ikke til brukere (første versjon gjorde det; kolonnen fjernes)
alter table nlm_private.visits drop column if exists player_id;
create index if not exists visits_created on nlm_private.visits (created_at);
-- Trafikk målt i nettleseren: bytes lastet fra GitHub Pages og fra Supabase-API-et for denne sidevisningen
alter table nlm_private.visits add column if not exists bytes bigint not null default 0;
alter table nlm_private.visits add column if not exists api_bytes bigint not null default 0;
create index if not exists visits_visitor on nlm_private.visits (visitor, created_at);
create table if not exists nlm_private.salts (
  day date primary key,
  salt text not null
);

-- Registrerer én sidevisning. Kalles automatisk av nlm/nlm.js på hver side.
-- p_visitor og p_token brukes ikke (beholdt så eldre sider ikke feiler). Besøk kobles aldri til en bruker.
-- Returnerer id-en til visningen, så nettsiden kan melde inn trafikk senere (nlm_visit_bytes).
drop function if exists public.nlm_track(text, text, text, text);
create or replace function public.nlm_track(p_path text, p_visitor text default null, p_token text default null, p_ref text default null, p_bytes bigint default 0, p_api_bytes bigint default 0) returns bigint
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare r text; h json; vid bigint; ip text; ua text; d date := (now() at time zone 'Europe/Oslo')::date; s text; v text;
begin
  p_path := left(coalesce(nullif(btrim(p_path), ''), '/'), 120);
  -- ref: bare vertsnavnet til siden de kom fra (f.eks. google.com)
  r := nullif(left(lower(btrim(coalesce(p_ref, ''))), 80), '');
  if r is not null and r !~ '^[a-z0-9.-]+$' then r := null; end if;
  -- dagens salt; gamle salt slettes
  select salt into s from nlm_private.salts where day = d;
  if s is null then
    delete from nlm_private.salts where day < d - 1;
    insert into nlm_private.salts(day, salt) values (d, encode(extensions.gen_random_bytes(16), 'hex'))
      on conflict (day) do nothing;
    select salt into s from nlm_private.salts where day = d;
  end if;
  begin h := current_setting('request.headers', true)::json; exception when others then h := null; end;
  ip := coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), h->>'x-real-ip', '');
  ua := coalesce(h->>'user-agent', '');
  if btrim(ip) = '' and ua = '' then ip := gen_random_uuid()::text; end if; -- ukjent: tell som ny besøkende
  v := left(encode(extensions.digest(s || '|' || btrim(ip) || '|' || ua, 'sha256'), 'hex'), 24);
  -- enkel sperre mot spam
  if (select count(*) from nlm_private.visits where visitor = v and created_at > now() - interval '1 hour') >= 300 then return null; end if;
  if (select count(*) from nlm_private.visits where created_at > now() - interval '1 hour') >= 20000 then return null; end if;
  insert into nlm_private.visits(path, visitor, ref, bytes, api_bytes)
    values (p_path, v, r, least(greatest(coalesce(p_bytes, 0), 0), 200000000), least(greatest(coalesce(p_api_bytes, 0), 0), 50000000))
    returning id into vid;
  return vid;
end $$;

-- Oppdaterer trafikken for en sidevisning (spill laster mer etter hvert). Bare de siste 12 timene, og bare oppover.
create or replace function public.nlm_visit_bytes(p_id bigint, p_bytes bigint, p_api_bytes bigint default 0) returns void
language sql security definer set search_path = public, nlm_private as $$
  update nlm_private.visits
     set bytes = greatest(bytes, least(greatest(coalesce(p_bytes, 0), 0), 200000000)),
         api_bytes = greatest(api_bytes, least(greatest(coalesce(p_api_bytes, 0), 0), 50000000))
   where id = p_id and created_at > now() - interval '12 hours' $$;

create or replace function nlm_private.require_jury(p_token text) returns uuid
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if not nlm_private.is_jury(pid) then raise exception 'Bare juryen kan se dette'; end if;
  return pid;
end $$;

-- Statistikk for de siste p_days dagene (norsk tid).
create or replace function public.nlm_admin_stats(p_token text, p_days integer default 30) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare d integer := least(greatest(coalesce(p_days, 30), 1), 366);
        since timestamptz; today date := (now() at time zone 'Europe/Oslo')::date;
begin
  perform nlm_private.require_jury(p_token);
  since := ((today - (d - 1))::timestamp) at time zone 'Europe/Oslo';
  return json_build_object(
    'days', d,
    'totals', (select json_build_object(
        'views', count(*),
        'visitors', count(distinct visitor),
        'today_views', count(*) filter (where (created_at at time zone 'Europe/Oslo')::date = today),
        'today_visitors', count(distinct visitor) filter (where (created_at at time zone 'Europe/Oslo')::date = today),
        'online', count(distinct visitor) filter (where created_at > now() - interval '5 minutes'))
      from nlm_private.visits where created_at >= since),
    'all_time', (select json_build_object('views', count(*), 'visitors', count(distinct visitor), 'since', min(created_at)) from nlm_private.visits),
    'per_day', (select coalesce(json_agg(x order by x.day), '[]') from (
        select g.day::date as day, count(v.id) as views, count(distinct v.visitor) as visitors
        from generate_series(today - (d - 1), today, interval '1 day') g(day)
        left join nlm_private.visits v on (v.created_at at time zone 'Europe/Oslo')::date = g.day::date and v.created_at >= since
        group by g.day) x),
    'pages', (select coalesce(json_agg(x order by x.views desc), '[]') from (
        select path, count(*) as views, count(distinct visitor) as visitors
        from nlm_private.visits where created_at >= since group by path order by count(*) desc limit 50) x),
    'usage', (select json_build_object(
        'db_bytes', pg_database_size(current_database()),
        'month_start', date_trunc('month', now() at time zone 'Europe/Oslo'),
        'month_views', count(*) filter (where created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'),
        'month_bytes', coalesce(sum(bytes) filter (where created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'), 0),
        'month_api_bytes', coalesce(sum(api_bytes) filter (where created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'), 0),
        'measured_views', count(*) filter (where bytes > 0 and created_at >= now() - interval '30 days'),
        'avg_bytes', coalesce(avg(bytes) filter (where bytes > 0 and created_at >= now() - interval '30 days'), 0),
        'avg_api_bytes', coalesce(avg(api_bytes) filter (where api_bytes > 0 and created_at >= now() - interval '30 days'), 0),
        'last_activity', max(created_at),
        'tables', (select coalesce(json_agg(t order by t.bytes desc), '[]') from (
            select c.relname as name, n.nspname as schema, pg_total_relation_size(c.oid) as bytes, c.reltuples::bigint as rows
            from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind = 'r' and n.nspname in ('public', 'nlm_private')) t))
      from nlm_private.visits where created_at >= least(now() - interval '30 days', date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo')),
    'refs', (select coalesce(json_agg(x order by x.views desc), '[]') from (
        select ref, count(*) as views, count(distinct visitor) as visitors
        from nlm_private.visits where created_at >= since and ref is not null group by ref order by count(*) desc limit 20) x)
  );
end $$;

-- Brukerliste: bare det som uansett er synlig på siden (highscore, Betting). Ingen innloggings- eller besøkstider. Bare juryen.
create or replace function public.nlm_admin_players(p_token text) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
begin
  perform nlm_private.require_jury(p_token);
  return (select coalesce(json_agg(x order by x.created_at), '[]') from (
    select p.id, p.username, p.created_at,
      nlm_private.is_jury(p.id) as jury,
      (select count(*) from public.scores s where s.player_id = p.id) as scores,
      (select count(distinct game) from public.scores s where s.player_id = p.id) as games,
      (select count(*) from public.trades t where t.player_id = p.id) as trades,
      (select count(*) from public.markets m where m.creator = p.id) as markets,
      round(nlm_private.balance(p.id)::numeric, 2) as balance
    from public.players p) x);
end $$;

-- Tilganger: tabellen er privat, funksjonene kan kalles fra nettsiden
revoke all on all tables in schema nlm_private from public, anon, authenticated;
revoke all on all sequences in schema nlm_private from public, anon, authenticated;
revoke all on function nlm_private.require_jury(text) from public, anon, authenticated;
revoke all on function public.nlm_track(text, text, text, text, bigint, bigint) from public;
revoke all on function public.nlm_visit_bytes(bigint, bigint, bigint) from public;
revoke all on function public.nlm_admin_stats(text, integer) from public;
revoke all on function public.nlm_admin_players(text) from public;
grant execute on function public.nlm_track(text, text, text, text, bigint, bigint) to anon, authenticated;
grant execute on function public.nlm_visit_bytes(bigint, bigint, bigint) to anon, authenticated;
grant execute on function public.nlm_admin_stats(text, integer) to anon, authenticated;
grant execute on function public.nlm_admin_players(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Online-kamper: Realtime-forbruk (samme innhold som supabase/flerspiller.sql) =====
-- Online-kamper i NLM Street Fighter: telling av Supabase Realtime-meldinger.
-- Kjør hele filen i Supabase SQL Editor (trygt å kjøre flere ganger).
--
-- Kampene går via Supabase Realtime Broadcast (ingenting lagres i databasen). Gratisplanen har
-- 2 millioner meldinger i måneden; hver melding teller én gang hos avsender og én gang hos mottaker.
-- Nettleserne teller hvor mange meldinger de sendte og mottok og melder inn summen her, per dag.
-- Ingenting om hvem som spilte lagres: bare tre tall per dag.
-- Juryen ser forbruket under «Kapasitet» på admin/ (nlm_admin_realtime).
--
-- Realtime må tillate offentlige kanaler: Project Settings → Realtime → «Allow public access» skal være på
-- (det er standard).

create table if not exists nlm_private.realtime_usage (
  day date primary key,
  messages bigint not null default 0,
  bytes bigint not null default 0,
  matches integer not null default 0
);

-- Kalles av nlm/realtime.js når en kamp er ferdig, når man forlater rommet eller lukker siden.
create or replace function public.nlm_realtime_usage(p_messages integer default 0, p_bytes bigint default 0, p_matches integer default 0) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare d date := (now() at time zone 'Europe/Oslo')::date;
begin
  p_messages := least(greatest(coalesce(p_messages, 0), 0), 200000);
  p_bytes := least(greatest(coalesce(p_bytes, 0), 0), 200000000);
  p_matches := least(greatest(coalesce(p_matches, 0), 0), 100);
  if p_messages = 0 and p_bytes = 0 and p_matches = 0 then return; end if;
  insert into nlm_private.realtime_usage as u (day, messages, bytes, matches)
    values (d, p_messages, p_bytes, p_matches)
    on conflict (day) do update set messages = u.messages + excluded.messages,
      bytes = u.bytes + excluded.bytes, matches = u.matches + excluded.matches;
end $$;

-- Forbruk denne måneden og siste 30 dager. Bare juryen.
create or replace function public.nlm_admin_realtime(p_token text) returns json
language plpgsql security definer set search_path = public, nlm_private as $$
declare ms date := date_trunc('month', now() at time zone 'Europe/Oslo')::date;
begin
  perform nlm_private.require_jury(p_token);
  return (select json_build_object(
    'month_messages', coalesce(sum(messages) filter (where day >= ms), 0),
    'month_bytes', coalesce(sum(bytes) filter (where day >= ms), 0),
    'month_matches', coalesce(sum(matches) filter (where day >= ms), 0),
    'last30_messages', coalesce(sum(messages) filter (where day > (now() at time zone 'Europe/Oslo')::date - 30), 0),
    'last30_matches', coalesce(sum(matches) filter (where day > (now() at time zone 'Europe/Oslo')::date - 30), 0))
    from nlm_private.realtime_usage);
end $$;

revoke all on table nlm_private.realtime_usage from public, anon, authenticated;
revoke all on function public.nlm_realtime_usage(integer, bigint, integer) from public;
revoke all on function public.nlm_admin_realtime(text) from public;
grant execute on function public.nlm_realtime_usage(integer, bigint, integer) to anon, authenticated;
grant execute on function public.nlm_admin_realtime(text) to anon, authenticated;

notify pgrst, 'reload schema';
