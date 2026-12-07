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
