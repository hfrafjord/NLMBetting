-- Lagret fremgang i spill (først brukt av Sangboken Hero), knyttet til innlogget bruker.
-- Da får man med seg kampanjer, rekorder og prestasjoner mellom enheter og nettlesere.
-- Kjøres ÉN gang i Supabase: SQL Editor → New query → lim inn hele fila → Run.
-- Trygg å kjøre på nytt.

create table if not exists nlm_private.progress (
  player_id uuid not null references public.players(id) on delete cascade,
  game text not null,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key (player_id, game)
);

create or replace function public.nlm_save_progress(p_token text, p_game text, p_data jsonb) returns void
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  if p_data is null or jsonb_typeof(p_data) <> 'object' then raise exception 'Ugyldige data'; end if;
  if length(p_data::text) > 200000 then raise exception 'For mye data'; end if;
  insert into nlm_private.progress(player_id, game, data, updated_at)
    values (pid, lower(p_game), p_data, now())
  on conflict (player_id, game) do update set data = excluded.data, updated_at = now();
end $$;

create or replace function public.nlm_load_progress(p_token text, p_game text) returns jsonb
language plpgsql security definer set search_path = public, nlm_private as $$
declare pid uuid := nlm_private.who(p_token);
begin
  return (select data from nlm_private.progress where player_id = pid and game = lower(p_game));
end $$;

revoke all on table nlm_private.progress from public, anon, authenticated;
revoke all on function public.nlm_save_progress(text, text, jsonb) from public;
revoke all on function public.nlm_load_progress(text, text) from public;
grant execute on function public.nlm_save_progress(text, text, jsonb) to anon, authenticated;
grant execute on function public.nlm_load_progress(text, text) to anon, authenticated;
