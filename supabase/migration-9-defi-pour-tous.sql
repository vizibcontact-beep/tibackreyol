-- ============================================================
--  Ti Bac Kréyol — migration 9 : défi du jour ouvert à tous,
--  classements par commune et par territoire, rappels sans compte
-- ============================================================

-- ---------- 1. Communes ----------
create table if not exists public.communes (
  terr text not null check (terr in ('MQ','GP','GF','SM','SB','DI')),
  nom  text not null,
  primary key (terr, nom)
);
alter table public.communes enable row level security;
drop policy if exists "Communes visibles" on public.communes;
create policy "Communes visibles" on public.communes for select using (true);
insert into public.communes (terr, nom) values
('MQ','Ajoupa-Bouillon'),
('MQ','Les Anses-d''Arlet'),
('MQ','Basse-Pointe'),
('MQ','Bellefontaine'),
('MQ','Le Carbet'),
('MQ','Case-Pilote'),
('MQ','Le Diamant'),
('MQ','Ducos'),
('MQ','Fonds-Saint-Denis'),
('MQ','Fort-de-France'),
('MQ','Le François'),
('MQ','Grand''Rivière'),
('MQ','Gros-Morne'),
('MQ','Le Lamentin'),
('MQ','Le Lorrain'),
('MQ','Macouba'),
('MQ','Le Marigot'),
('MQ','Le Marin'),
('MQ','Le Morne-Rouge'),
('MQ','Le Morne-Vert'),
('MQ','Le Prêcheur'),
('MQ','Rivière-Pilote'),
('MQ','Rivière-Salée'),
('MQ','Le Robert'),
('MQ','Saint-Esprit'),
('MQ','Saint-Joseph'),
('MQ','Saint-Pierre'),
('MQ','Sainte-Anne'),
('MQ','Sainte-Luce'),
('MQ','Sainte-Marie'),
('MQ','Schœlcher'),
('MQ','La Trinité'),
('MQ','Les Trois-Îlets'),
('MQ','Le Vauclin'),
('GP','Les Abymes'),
('GP','Anse-Bertrand'),
('GP','Baie-Mahault'),
('GP','Baillif'),
('GP','Basse-Terre'),
('GP','Bouillante'),
('GP','Capesterre-Belle-Eau'),
('GP','Capesterre-de-Marie-Galante'),
('GP','Deshaies'),
('GP','La Désirade'),
('GP','Gourbeyre'),
('GP','Le Gosier'),
('GP','Goyave'),
('GP','Grand-Bourg'),
('GP','Lamentin'),
('GP','Morne-à-l''Eau'),
('GP','Le Moule'),
('GP','Petit-Bourg'),
('GP','Petit-Canal'),
('GP','Pointe-à-Pitre'),
('GP','Pointe-Noire'),
('GP','Port-Louis'),
('GP','Saint-Claude'),
('GP','Saint-François'),
('GP','Saint-Louis'),
('GP','Sainte-Anne'),
('GP','Sainte-Rose'),
('GP','Terre-de-Bas'),
('GP','Terre-de-Haut'),
('GP','Trois-Rivières'),
('GP','Vieux-Fort'),
('GP','Vieux-Habitants'),
('GF','Apatou'),
('GF','Awala-Yalimapo'),
('GF','Camopi'),
('GF','Cayenne'),
('GF','Grand-Santi'),
('GF','Iracoubo'),
('GF','Kourou'),
('GF','Macouria'),
('GF','Mana'),
('GF','Maripasoula'),
('GF','Matoury'),
('GF','Montsinéry-Tonnegrande'),
('GF','Ouanary'),
('GF','Papaïchton'),
('GF','Régina'),
('GF','Rémire-Montjoly'),
('GF','Roura'),
('GF','Saint-Élie'),
('GF','Saint-Georges'),
('GF','Saint-Laurent-du-Maroni'),
('GF','Saül'),
('GF','Sinnamary'),
('SM','Saint-Martin'),
('SB','Saint-Barthélemy'),
('DI','Hexagone'),
('DI','Ailleurs dans le monde')
on conflict do nothing;

-- ---------- 2. Scores du défi (avec ou sans compte) ----------
create table if not exists public.defi_jour (
  day        text not null check (day ~ '^\d{4}-\d{2}-\d{2}$'),
  device     text not null check (char_length(device) between 8 and 64),
  user_id    uuid references public.profiles(id) on delete set null,
  pseudo     text not null check (char_length(pseudo) between 2 and 20),
  terr       text not null,
  commune    text not null,
  pts        integer not null check (pts between 0 and 400),
  found      integer not null check (found between 0 and 80),
  created_at timestamptz not null default now(),
  primary key (day, device),
  foreign key (terr, commune) references public.communes (terr, nom)
);
create unique index if not exists defi_jour_user_day on public.defi_jour (day, user_id) where user_id is not null;
create index if not exists defi_jour_day_pts on public.defi_jour (day, pts desc);
alter table public.defi_jour enable row level security;
-- aucune lecture directe (l'identifiant du téléphone reste privé) : tout passe par les fonctions ci-dessous
drop policy if exists "Admin efface un score" on public.defi_jour;
create policy "Admin efface un score" on public.defi_jour for delete using (public.is_admin());

create or replace function public.defi_today() returns text
language sql stable as $$ select to_char((now() at time zone 'UTC') - interval '4 hours', 'YYYY-MM-DD') $$;

create or replace function public.submit_defi(p_device text, p_pseudo text, p_terr text, p_commune text, p_pts int, p_found int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d text := public.defi_today(); ps text; ok int; rk int; tot int;
begin
  ps := left(regexp_replace(trim(coalesce(p_pseudo, '')), '\s+', ' ', 'g'), 20);
  if auth.uid() is not null then
    select coalesce(left(pseudo, 20), ps) into ps from public.profiles where id = auth.uid();
  end if;
  if char_length(coalesce(ps, '')) < 2 then raise exception 'Choisis un pseudo (2 caractères minimum)'; end if;
  if not exists (select 1 from public.communes where terr = p_terr and nom = p_commune) then raise exception 'Commune inconnue'; end if;
  insert into public.defi_jour (day, device, user_id, pseudo, terr, commune, pts, found)
    values (d, p_device, auth.uid(), ps, p_terr, p_commune, greatest(0, least(coalesce(p_pts, 0), 400)), greatest(0, least(coalesce(p_found, 0), 80)))
    on conflict do nothing;
  get diagnostics ok = row_count;
  select count(*) + 1 into rk from public.defi_jour where day = d and pts > coalesce((select pts from public.defi_jour where day = d and device = p_device), 0);
  select count(*) into tot from public.defi_jour where day = d;
  return jsonb_build_object('saved', ok = 1, 'rank', rk, 'total', tot);
end $$;
revoke all on function public.submit_defi(text, text, text, text, int, int) from public;
grant execute on function public.submit_defi(text, text, text, text, int, int) to anon, authenticated;

-- Tous les classements du défi en un appel
create or replace function public.classement_defi(p_device text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with t as (select public.defi_today() d),
  w as (select to_char(date_trunc('week', (select d from t)::date), 'YYYY-MM-DD') ws),
  jour as (select * from public.defi_jour where day = (select d from t)),
  sem  as (select * from public.defi_jour where day >= (select ws from w) and day <= (select d from t))
  select jsonb_build_object(
    'day', (select d from t), 'week', (select ws from w),
    'players_day', coalesce((select jsonb_agg(x) from (select pseudo, terr, commune, pts, found, device = p_device as me from jour order by pts desc, found desc, created_at limit 100) x), '[]'),
    'players_week', coalesce((select jsonb_agg(x) from (
        select (array_agg(pseudo order by created_at desc))[1] pseudo, (array_agg(terr order by created_at desc))[1] terr, (array_agg(commune order by created_at desc))[1] commune,
               sum(pts) pts, count(*) days, bool_or(device = p_device) me
        from sem group by coalesce(user_id::text, device) order by sum(pts) desc limit 100) x), '[]'),
    'communes_day', coalesce((select jsonb_agg(x) from (select terr, commune, sum(pts) pts, count(*) n from jour group by 1, 2 order by 3 desc, 4 desc limit 60) x), '[]'),
    'communes_week', coalesce((select jsonb_agg(x) from (select terr, commune, sum(pts) pts, count(distinct coalesce(user_id::text, device)) n from sem group by 1, 2 order by 3 desc, 4 desc limit 60) x), '[]'),
    'terr_day', coalesce((select jsonb_agg(x) from (select terr, sum(pts) pts, count(*) n from jour group by 1 order by 2 desc) x), '[]'),
    'terr_week', coalesce((select jsonb_agg(x) from (select terr, sum(pts) pts, count(distinct coalesce(user_id::text, device)) n from sem group by 1 order by 2 desc) x), '[]')
  )
$$;
revoke all on function public.classement_defi(text) from public;
grant execute on function public.classement_defi(text) to anon, authenticated;

-- ---------- 3. Rappels sur le téléphone, même sans compte ----------
alter table public.push_subs alter column user_id drop not null;
alter table public.push_subs add column if not exists device text check (device is null or char_length(device) between 8 and 64);

create or replace function public.save_push_guest(p_endpoint text, p_p256dh text, p_auth text, p_device text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := null;
begin
  if char_length(coalesce(p_endpoint, '')) not between 10 and 999 or p_endpoint !~ '^https://' then raise exception 'Abonnement invalide'; end if;
  if auth.uid() is not null and exists (select 1 from public.profiles where id = auth.uid()) then uid := auth.uid(); end if;
  delete from public.push_subs where endpoint = p_endpoint;
  insert into public.push_subs (endpoint, user_id, device, p256dh, auth, daily, invites)
    values (p_endpoint, uid, p_device, p_p256dh, p_auth, true, uid is not null);
end $$;
revoke all on function public.save_push_guest(text, text, text, text) from public;
grant execute on function public.save_push_guest(text, text, text, text) to anon, authenticated;

-- Se désabonner : connaître l'adresse d'abonnement (secrète, propre au téléphone) suffit
create or replace function public.remove_push(p_endpoint text) returns void
language sql security definer set search_path = public as $$ delete from public.push_subs where endpoint = p_endpoint $$;
revoke all on function public.remove_push(text) from public;
grant execute on function public.remove_push(text) to anon, authenticated;

-- ---------- 4. Nettoyage : scores du défi gardés 12 mois ----------
select cron.schedule('jk-defi-nettoyage', '29 7 * * *', $$delete from public.defi_jour where created_at < now() - interval '12 months'$$);

-- ---------- 5. Rappel à 18 h, heure du téléphone (Antilles, Guyane, Hexagone…) ----------
alter table public.push_subs add column if not exists tz text check (tz is null or char_length(tz) < 60);
drop function if exists public.save_push_guest(text, text, text, text);
create or replace function public.save_push_guest(p_endpoint text, p_p256dh text, p_auth text, p_device text, p_tz text default null) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := null;
begin
  if char_length(coalesce(p_endpoint, '')) not between 10 and 999 or p_endpoint !~ '^https://' then raise exception 'Abonnement invalide'; end if;
  if auth.uid() is not null and exists (select 1 from public.profiles where id = auth.uid()) then uid := auth.uid(); end if;
  delete from public.push_subs where endpoint = p_endpoint;
  insert into public.push_subs (endpoint, user_id, device, tz, p256dh, auth, daily, invites)
    values (p_endpoint, uid, p_device, left(p_tz, 59), p_p256dh, p_auth, true, uid is not null);
end $$;
revoke all on function public.save_push_guest(text, text, text, text, text) from public;
grant execute on function public.save_push_guest(text, text, text, text, text) to anon, authenticated;
select cron.unschedule('tibac-rappel-defi');
select cron.schedule('tibac-rappel-defi', '0 * * * *', $$select public.ping_notify('daily')$$);

-- ---------- 6. Admin : retirer un pseudo du classement du jour ----------
create or replace function public.admin_defi_delete(p_pseudo text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.is_admin() then raise exception 'Réservé à l''éditrice'; end if;
  delete from public.defi_jour where day = public.defi_today() and pseudo = p_pseudo;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.admin_defi_delete(text) from public, anon;
grant execute on function public.admin_defi_delete(text) to authenticated;
