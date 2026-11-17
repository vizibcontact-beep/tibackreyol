-- ============================================================
--  Ti Bac Kréyol — migration 9
--  1. Rappel de 18 h pour tous (même sans compte), à l'heure de chaque joueur
--  2. Défi de la semaine (un thème du lundi au dimanche, son classement)
-- ============================================================

-- ---------- 1. Notifications sans compte + fuseau horaire ----------
alter table public.push_subs alter column user_id drop not null;
alter table public.push_subs add column if not exists tz text not null default 'America/Martinique'
  check (char_length(tz) < 64);

-- Enregistre le téléphone : connecté ou non. Le fuseau sert à envoyer le rappel à 18 h chez le joueur.
create or replace function public.save_push(p_endpoint text, p_p256dh text, p_auth text, p_tz text,
                                            p_daily boolean default true, p_invites boolean default true)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); z text;
begin
  if p_endpoint is null or p_endpoint !~ '^https://' or char_length(p_endpoint) >= 1000 then raise exception 'Abonnement invalide'; end if;
  if uid is not null and not exists (select 1 from public.profiles where id = uid) then uid := null; end if;
  z := case when exists (select 1 from pg_timezone_names where name = p_tz) then p_tz else 'America/Martinique' end;
  if exists (select 1 from public.push_subs where endpoint = p_endpoint) then
    update public.push_subs set p256dh = p_p256dh, auth = p_auth, tz = z,
      daily = coalesce(p_daily, true), invites = coalesce(p_invites, true),
      user_id = coalesce(uid, user_id)
    where endpoint = p_endpoint;
  else
    if uid is null and (select count(*) from public.push_subs where user_id is null) >= 50000 then
      raise exception 'Trop d''abonnements';
    end if;
    insert into public.push_subs (endpoint, user_id, p256dh, auth, daily, invites, tz)
      values (p_endpoint, uid, p_p256dh, p_auth, coalesce(p_daily, true), coalesce(p_invites, true), z);
  end if;
end $$;

-- Retirer le rappel de ce téléphone (seul le téléphone connaît son adresse d'abonnement)
create or replace function public.drop_push(p_endpoint text) returns void
language sql security definer set search_path = public as $$
  delete from public.push_subs where endpoint = p_endpoint;
$$;

revoke all on function public.save_push(text, text, text, text, boolean, boolean) from public;
grant execute on function public.save_push(text, text, text, text, boolean, boolean) to anon, authenticated;
revoke all on function public.drop_push(text) from public;
grant execute on function public.drop_push(text) to anon, authenticated;

-- ---------- 2. Défi de la semaine ----------
create table if not exists public.weeklyscores (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  week       text not null check (week ~ '^\d{4}-\d{2}-\d{2}$'),
  avatar     text,
  pts        integer not null default 0 check (pts between 0 and 1000),
  found      integer not null default 0 check (found between 0 and 200),
  done       boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, week)
);
create index if not exists weeklyscores_week_idx on public.weeklyscores (week, pts desc);
alter table public.weeklyscores enable row level security;
drop policy if exists "Scores de la semaine visibles par tous" on public.weeklyscores;
drop policy if exists "Enregistrer son défi de la semaine" on public.weeklyscores;
drop policy if exists "Mettre à jour son défi de la semaine" on public.weeklyscores;
create policy "Scores de la semaine visibles par tous" on public.weeklyscores for select using (true);
create policy "Enregistrer son défi de la semaine" on public.weeklyscores for insert with check (auth.uid() = user_id);
create policy "Mettre à jour son défi de la semaine" on public.weeklyscores for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
grant select, insert, update on public.weeklyscores to authenticated;
grant select on public.weeklyscores to anon;
do $$ begin
  alter publication supabase_realtime add table public.weeklyscores;
exception when duplicate_object then null; end $$;

-- ---------- 3. Tâches planifiées ----------
-- Le rappel part maintenant toutes les heures : la fonction « notify » n'écrit
-- qu'aux téléphones où il est 18 h.
select cron.unschedule('tibac-rappel-defi');
select cron.schedule('tibac-rappel-defi', '0 * * * *', $$select public.ping_notify('daily')$$);
-- Scores du défi de la semaine : gardés 12 mois, comme ceux du défi du jour
select cron.schedule('tibac-semaine-nettoyage', '29 7 * * *',
  $$delete from public.weeklyscores where updated_at < now() - interval '12 months'$$);
