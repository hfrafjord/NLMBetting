-- Optimalisering (2026-12-10): mindre trafikk fra Supabase.
-- Kjøres ÉN gang i Supabase: SQL Editor → New query → lim inn hele fila → Run. Trygg å kjøre på nytt.
-- Krever at schema.sql og flervalg.sql er kjørt fra før.
--
-- 1) nlm_stamp(): et lite «fingeravtrykk» av databasen (et par hundre byte). NLM Betting og
--    highscore-sidene spør etter dette i stedet for å hente alle tabellene hver gang, og henter
--    bare det som faktisk er endret.
-- 2) nlm_top_scores(): topp N per spill, regnet ut i databasen. Før ble beste resultat for alle
--    spillere i alle spill sendt til nettleseren, selv om bare topp 5/10 ble vist.

create or replace function public.nlm_stamp() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    't', (select count(*) || '.' || coalesce(max(id), 0) from public.trades),
    'm', (select count(*) || '.' || coalesce(md5(string_agg(id::text || status, ',' order by id)), '') from public.markets),
    'a', (select count(*) || '.' || coalesce(max(id), 0) from public.awards),
    'c', (select count(*) || '.' || coalesce(max(id), 0) from public.claims),
    'p', (select count(*) || '.' || coalesce(max(created_at)::text, '') from public.players),
    'j', (select coalesce(md5(string_agg(player_id::text, ',' order by player_id)), '') from public.jury),
    's', (select count(*) || '.' || coalesce(max(id), 0) from public.scores)
  ) $$;

-- Gjør DISTINCT ON i highscores-visningen rask (beste resultat per spiller per spill)
create index if not exists scores_game_player_score on public.scores (game, player_id, score desc, created_at);

create or replace function public.nlm_top_scores(p_limit integer default 5) returns table (game text, player_id uuid, username text, score numeric, rank integer)
language sql stable security definer set search_path = public as $$
  select game, player_id, username, score, rank::integer from (
    select h.game, h.player_id, h.username, h.score,
           row_number() over (partition by h.game order by h.score desc, h.created_at) as rank
    from public.highscores h
  ) x
  where rank <= least(greatest(coalesce(p_limit, 5), 1), 50)
  order by game, rank $$;

revoke all on function public.nlm_stamp() from public;
revoke all on function public.nlm_top_scores(integer) from public;
grant execute on function public.nlm_stamp() to anon, authenticated;
grant execute on function public.nlm_top_scores(integer) to anon, authenticated;

notify pgrst, 'reload schema';
