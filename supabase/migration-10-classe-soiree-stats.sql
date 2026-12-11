-- ============================================================
--  Ti Bac Kréyol — migration 10 : mode « Classe / Soirée quiz »,
--  statistiques de l'objectif (joueurs par jour), retrait d'un pseudo
-- ============================================================

-- ---------- 1. Salles (une partie animée sur grand écran, joueurs sur téléphone sans compte) ----------
create table if not exists public.salles (
  code       text primary key check (code ~ '^\d{5}$'),
  host_token text not null,
  titre      text not null default 'Partie Ti Bac Kréyol' check (char_length(titre) <= 60),
  dur        integer not null default 60 check (dur in (45, 60, 90, 120)),
  round      integer not null default 0,
  theme      integer,
  started_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.salle_joueurs (
  code      text not null references public.salles(code) on delete cascade,
  device    text not null check (char_length(device) between 8 and 64),
  pseudo    text not null check (char_length(pseudo) between 2 and 20),
  equipe    text check (equipe is null or char_length(equipe) <= 20),
  joined_at timestamptz not null default now(),
  primary key (code, device)
);
create table if not exists public.salle_scores (
  code   text not null references public.salles(code) on delete cascade,
  round  integer not null,
  device text not null,
  pts    integer not null check (pts between 0 and 400),
  found  integer not null check (found between 0 and 80),
  at     timestamptz not null default now(),
  primary key (code, round, device)
);
alter table public.salles enable row level security;
alter table public.salle_joueurs enable row level security;
alter table public.salle_scores enable row level security;
-- aucune lecture directe : tout passe par les fonctions ci-dessous

create or replace function public.creer_salle(p_titre text, p_dur int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text; t text := encode(extensions.gen_random_bytes(18), 'hex'); n int := 0;
begin
  if (select count(*) from public.salles where created_at > now() - interval '1 hour') > 300 then raise exception 'Trop de parties créées, réessaie plus tard'; end if;
  loop
    c := lpad((10000 + floor(random() * 90000))::int::text, 5, '0');
    exit when not exists (select 1 from public.salles where code = c);
    n := n + 1; if n > 50 then raise exception 'Réessaie'; end if;
  end loop;
  insert into public.salles (code, host_token, titre, dur)
    values (c, t, coalesce(nullif(left(trim(p_titre), 60), ''), 'Partie Ti Bac Kréyol'), case when p_dur in (45, 60, 90, 120) then p_dur else 60 end);
  return jsonb_build_object('code', c, 'token', t);
end $$;

create or replace function public.salle_rejoindre(p_code text, p_device text, p_pseudo text, p_equipe text) returns text
language plpgsql security definer set search_path = public as $$
declare ps text := left(regexp_replace(trim(coalesce(p_pseudo, '')), '\s+', ' ', 'g'), 20);
        eq text := nullif(left(regexp_replace(trim(coalesce(p_equipe, '')), '\s+', ' ', 'g'), 20), '');
begin
  if not exists (select 1 from public.salles where code = p_code and created_at > now() - interval '1 day') then return 'Code inconnu ou partie terminée.'; end if;
  if char_length(ps) < 2 then return 'Choisis un pseudo (2 caractères minimum).'; end if;
  if (select count(*) from public.salle_joueurs where code = p_code and device <> p_device) >= 60 then return 'La partie est complète (60 joueurs).'; end if;
  if exists (select 1 from public.salle_joueurs where code = p_code and lower(pseudo) = lower(ps) and device <> p_device) then return 'Ce pseudo est déjà pris dans cette partie.'; end if;
  insert into public.salle_joueurs (code, device, pseudo, equipe) values (p_code, p_device, ps, eq)
    on conflict (code, device) do update set pseudo = excluded.pseudo, equipe = excluded.equipe;
  return null;
end $$;

create or replace function public.salle_lancer(p_code text, p_token text, p_theme int) returns text
language plpgsql security definer set search_path = public as $$
begin
  update public.salles set round = round + 1, theme = p_theme, started_at = now()
    where code = p_code and host_token = p_token;
  if not found then return 'Action réservée à l''animateur.'; end if;
  return null;
end $$;

create or replace function public.salle_retirer(p_code text, p_token text, p_device text) returns void
language sql security definer set search_path = public as $$
  delete from public.salle_joueurs j using public.salles s
   where s.code = p_code and s.host_token = p_token and j.code = s.code and j.device = p_device;
$$;

create or replace function public.salle_score(p_code text, p_device text, p_round int, p_pts int, p_found int) returns void
language plpgsql security definer set search_path = public as $$
declare s public.salles;
begin
  select * into s from public.salles where code = p_code;
  if s is null or s.round <> p_round or now() > s.started_at + make_interval(secs => s.dur + 45) then return; end if;
  if not exists (select 1 from public.salle_joueurs where code = p_code and device = p_device) then return; end if;
  insert into public.salle_scores (code, round, device, pts, found)
    values (p_code, p_round, p_device, greatest(0, least(coalesce(p_pts, 0), 400)), greatest(0, least(coalesce(p_found, 0), 80)))
    on conflict do nothing;
end $$;

create or replace function public.salle_etat(p_code text, p_device text, p_token text default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when s.code is null then null else jsonb_build_object(
    'code', s.code, 'titre', s.titre, 'dur', s.dur, 'round', s.round, 'theme', s.theme,
    'elapsed', case when s.started_at is null then null else extract(epoch from now() - s.started_at) end,
    'host', s.host_token = p_token,
    'me', (select jsonb_build_object('pseudo', pseudo, 'equipe', equipe) from public.salle_joueurs where code = s.code and device = p_device),
    'joueurs', coalesce((select jsonb_agg(x order by x.total desc, x.pseudo) from (
        select j.pseudo, j.equipe, j.device = p_device as me,
               case when s.host_token = p_token then j.device end as dev,
               coalesce((select sum(pts) from public.salle_scores c where c.code = s.code and c.device = j.device), 0) as total,
               (select pts from public.salle_scores c where c.code = s.code and c.device = j.device and c.round = s.round) as manche,
               (select found from public.salle_scores c where c.code = s.code and c.device = j.device and c.round = s.round) as trouve
        from public.salle_joueurs j where j.code = s.code) x), '[]'),
    'equipes', coalesce((select jsonb_agg(x order by x.total desc) from (
        select j.equipe, count(*) n, coalesce(sum((select sum(pts) from public.salle_scores c where c.code = s.code and c.device = j.device)), 0) total
        from public.salle_joueurs j where j.code = s.code and j.equipe is not null group by j.equipe) x), '[]')
  ) end
  from (select 1) one left join public.salles s on s.code = p_code and s.created_at > now() - interval '1 day';
$$;

revoke all on function public.creer_salle(text, int), public.salle_rejoindre(text, text, text, text), public.salle_lancer(text, text, int),
  public.salle_retirer(text, text, text), public.salle_score(text, text, int, int, int), public.salle_etat(text, text, text) from public;
grant execute on function public.creer_salle(text, int), public.salle_rejoindre(text, text, text, text), public.salle_lancer(text, text, int),
  public.salle_retirer(text, text, text), public.salle_score(text, text, int, int, int), public.salle_etat(text, text, text) to anon, authenticated;

select cron.schedule('jk-salles-nettoyage', '41 7 * * *', $$delete from public.salles where created_at < now() - interval '2 days'$$);

-- ---------- 2. Admin : retirer un pseudo du classement du jour ----------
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

-- ---------- 3. Admin : objectif « joueurs par jour » ----------
create or replace function public.admin_stats() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Réservé à l''éditrice'; end if;
  return jsonb_build_object(
    'jours', coalesce((select jsonb_agg(x order by x.day desc) from (
        select day, count(*) joueurs, count(*) filter (where terr = 'MQ') mq, count(*) filter (where terr = 'GP') gp,
               count(*) filter (where terr = 'GF') gf, count(*) filter (where terr not in ('MQ','GP','GF')) autres
        from public.defi_jour where day >= to_char(now() - interval '35 days', 'YYYY-MM-DD') group by day) x), '[]'),
    'salles_7j', (select count(*) from public.salles where created_at > now() - interval '7 days' and round > 0),
    'joueurs_salles_7j', (select count(*) from public.salle_joueurs j join public.salles s using (code) where s.created_at > now() - interval '7 days'),
    'rappels', (select count(*) from public.push_subs where daily),
    'comptes', (select count(*) from public.profiles where pseudo is not null)
  );
end $$;
revoke all on function public.admin_stats() from public, anon;
grant execute on function public.admin_stats() to authenticated;
