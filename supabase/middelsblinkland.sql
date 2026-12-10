-- Middelsblinkland: naboer. Viser figuren og huset til andre spillere (bare brukernavn, figur og rom).
-- Figur, hus og glimt lagres med nlm_save_progress (supabase/fremgang.sql), som må være kjørt først.
-- Spillere kan skru av deling i «Mitt hus» (share = false).
-- Kjøres ÉN gang i Supabase: SQL Editor → New query → lim inn hele fila → Run. Trygg å kjøre på nytt.

create or replace function public.nlm_mb_neighbors(p_token text)
returns table(username text, look jsonb, house jsonb)
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  return query
    select p.username, pr.data->'look', pr.data->'house'
    from nlm_private.progress pr
    join public.players p on p.id = pr.player_id
    where pr.game = 'middelsblinkland'
      and pr.player_id <> pid
      and jsonb_typeof(pr.data->'look') = 'object'
      and coalesce(pr.data->>'share', 'true') <> 'false'
      and coalesce(pr.data->>'made', 'false') = 'true'
    order by random()
    limit 6;
end $$;

revoke all on function public.nlm_mb_neighbors(text) from public;
grant execute on function public.nlm_mb_neighbors(text) to anon, authenticated;
