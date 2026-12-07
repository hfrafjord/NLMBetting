-- NLM: besøksstatistikk og brukerliste for juryen (admin)
-- Kjør hele filen én gang i Supabase: SQL Editor → New query → lim inn → Run.
-- Krever at schema.sql allerede er kjørt.
--
-- Besøk lagres i nlm_private.visits, som nettsiden ikke kan lese direkte.
-- Nettsiden kan bare legge til en sidevisning (nlm_track). Bare juryen kan hente
-- statistikk og brukerliste (nlm_admin_stats, nlm_admin_players); det sjekkes i databasen.
-- Ingenting lagres i brukerens nettleser (ingen informasjonskapsel/localStorage), så det trengs
-- ikke samtykkebanner etter ekomloven § 3-15. En besøkende telles som en hash av IP-adresse +
-- nettleser + et tilfeldig dagssalt. Saltet slettes etter to dager, så hashen kan ikke føres
-- tilbake til en IP, og samme person får ny id hver dag. IP-adressen lagres aldri.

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
