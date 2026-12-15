-- Besøk per nettside: skiller NLM spill (nlmspill.github.io) og NLM Betting (hfrafjord.github.io/NLMBetting).
-- Begge sidene bruker samme database. Hver sidevisning får nå en «site» ut fra hvilken nettside
-- forespørselen kom fra (Origin/Referer-headeren). Eldre visninger regnes som NLM Betting.
-- admin/ på begge sidene kan da velge «NLM spill», «NLM Betting» eller «Begge».
-- Trafikk mot GitHub Pages telles per side (to ulike Pages-sider), Supabase-trafikken er felles.
-- Kjøres én gang i Supabase SQL Editor, etter besok.sql. Trygt å kjøre flere ganger.

alter table nlm_private.visits add column if not exists site text not null default 'nlmbetting';
create index if not exists visits_site_created on nlm_private.visits(site, created_at);

create or replace function public.nlm_track(p_path text, p_visitor text default null, p_token text default null, p_ref text default null, p_bytes bigint default 0, p_api_bytes bigint default 0) returns bigint
language plpgsql security definer set search_path = public, nlm_private, extensions as $$
declare st text; r text; h json; vid bigint; ip text; ua text; d date := (now() at time zone 'Europe/Oslo')::date; s text; v text;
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
  -- hvilken nettside visningen kom fra, ut fra Origin/Referer (NLM spill eller NLM Betting)
  st := case when lower(coalesce(h->>'origin', '') || ' ' || coalesce(h->>'referer', '')) like '%nlmspill%' then 'nlmspill' else 'nlmbetting' end;
  if btrim(ip) = '' and ua = '' then ip := gen_random_uuid()::text; end if; -- ukjent: tell som ny besøkende
  v := left(encode(extensions.digest(s || '|' || btrim(ip) || '|' || ua, 'sha256'), 'hex'), 24);
  -- enkel sperre mot spam
  if (select count(*) from nlm_private.visits where visitor = v and created_at > now() - interval '1 hour') >= 300 then return null; end if;
  if (select count(*) from nlm_private.visits where created_at > now() - interval '1 hour') >= 20000 then return null; end if;
  insert into nlm_private.visits(path, visitor, ref, bytes, api_bytes, site)
    values (p_path, v, r, least(greatest(coalesce(p_bytes, 0), 0), 200000000), least(greatest(coalesce(p_api_bytes, 0), 0), 50000000), st)
    returning id into vid;
  return vid;
end $$;

drop function if exists public.nlm_admin_stats(text, integer);
create or replace function public.nlm_admin_stats(p_token text, p_days integer default 30, p_site text default null) returns json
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
      from nlm_private.visits where created_at >= since and (p_site is null or site = p_site)),
    'all_time', (select json_build_object('views', count(*), 'visitors', count(distinct visitor), 'since', min(created_at)) from nlm_private.visits where (p_site is null or site = p_site)),
    'per_day', (select coalesce(json_agg(x order by x.day), '[]') from (
        select g.day::date as day, count(v.id) as views, count(distinct v.visitor) as visitors
        from generate_series(today - (d - 1), today, interval '1 day') g(day)
        left join nlm_private.visits v on (v.created_at at time zone 'Europe/Oslo')::date = g.day::date and v.created_at >= since and (p_site is null or v.site = p_site)
        group by g.day) x),
    'pages', (select coalesce(json_agg(x order by x.views desc), '[]') from (
        select path, count(*) as views, count(distinct visitor) as visitors
        from nlm_private.visits where created_at >= since and (p_site is null or site = p_site) group by path order by count(*) desc limit 50) x),
    'usage', (select json_build_object(
        'db_bytes', pg_database_size(current_database()),
        'month_start', date_trunc('month', now() at time zone 'Europe/Oslo'),
        'month_views', count(*) filter (where (p_site is null or site = p_site) and created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'),
        'month_bytes', coalesce(sum(bytes) filter (where (p_site is null or site = p_site) and created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'), 0),
        'month_api_bytes', coalesce(sum(api_bytes) filter (where created_at >= date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo'), 0),
        'measured_views', count(*) filter (where (p_site is null or site = p_site) and bytes > 0 and created_at >= now() - interval '30 days'),
        'avg_bytes', coalesce(avg(bytes) filter (where (p_site is null or site = p_site) and bytes > 0 and created_at >= now() - interval '30 days'), 0),
        'avg_api_bytes', coalesce(avg(api_bytes) filter (where api_bytes > 0 and created_at >= now() - interval '30 days'), 0),
        'last_activity', max(created_at),
        'site', p_site,
        'tables', (select coalesce(json_agg(t order by t.bytes desc), '[]') from (
            select c.relname as name, n.nspname as schema, pg_total_relation_size(c.oid) as bytes, c.reltuples::bigint as rows
            from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where c.relkind = 'r' and n.nspname in ('public', 'nlm_private')) t))
      from nlm_private.visits where created_at >= least(now() - interval '30 days', date_trunc('month', now() at time zone 'Europe/Oslo') at time zone 'Europe/Oslo')),
    'refs', (select coalesce(json_agg(x order by x.views desc), '[]') from (
        select ref, count(*) as views, count(distinct visitor) as visitors
        from nlm_private.visits where created_at >= since and (p_site is null or site = p_site) and ref is not null group by ref order by count(*) desc limit 20) x)
  );
end $$;

revoke all on function public.nlm_admin_stats(text, integer, text) from public;
grant execute on function public.nlm_admin_stats(text, integer, text) to anon, authenticated;
grant execute on function public.nlm_track(text, text, text, text, bigint, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
