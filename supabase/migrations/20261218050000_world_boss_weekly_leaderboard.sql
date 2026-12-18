create table if not exists public.world_boss_weekly_scores (
  week_start date not null,
  profile_id uuid not null references public.profiles (id) on delete cascade,
  total_damage bigint not null default 0 check (total_damage >= 0),
  primary key (week_start, profile_id)
);

create index if not exists world_boss_weekly_scores_leaderboard_idx
  on public.world_boss_weekly_scores (week_start, total_damage desc);

alter table public.world_boss_weekly_scores enable row level security;
revoke all on public.world_boss_weekly_scores
  from public, anon, authenticated;
grant select on table public.world_boss_weekly_scores to service_role;

create or replace function public.current_world_boss_leaderboard_week()
returns date
language sql
volatile
set search_path = ''
as $$
  select (
    date_trunc(
      'week',
      (clock_timestamp() at time zone 'Asia/Manila') + interval '1 day'
    ) - interval '1 day'
  )::date;
$$;

revoke all on function public.current_world_boss_leaderboard_week()
  from public, anon, authenticated;

do $$
declare
  current_week_start date := public.current_world_boss_leaderboard_week();
begin
  insert into public.world_boss_weekly_scores (
    week_start,
    profile_id,
    total_damage
  )
  select
    current_week_start,
    participant.profile_id,
    sum(participant.total_damage)::bigint
  from public.world_boss_participants as participant
  join public.world_boss_events as event
    on event.week_start = participant.week_start
  where participant.week_start >= current_week_start
    and participant.week_start < current_week_start + 7
  group by participant.profile_id
  on conflict (week_start, profile_id) do nothing;
end;
$$;

create or replace function public.track_world_boss_weekly_damage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  damage_delta bigint;
begin
  if tg_op = 'INSERT' then
    damage_delta := new.total_damage;
  else
    damage_delta := new.total_damage - old.total_damage;
  end if;

  if damage_delta > 0 then
    insert into public.world_boss_weekly_scores (
      week_start,
      profile_id,
      total_damage
    )
    values (
      public.current_world_boss_leaderboard_week(),
      new.profile_id,
      damage_delta
    )
    on conflict (week_start, profile_id) do update
    set total_damage =
      public.world_boss_weekly_scores.total_damage + excluded.total_damage;
  elsif tg_op = 'INSERT' then
    insert into public.world_boss_weekly_scores (
      week_start,
      profile_id,
      total_damage
    )
    values (
      public.current_world_boss_leaderboard_week(),
      new.profile_id,
      0
    )
    on conflict (week_start, profile_id) do nothing;
  end if;

  return new;
end;
$$;

revoke all on function public.track_world_boss_weekly_damage()
  from public, anon, authenticated;

drop trigger if exists world_boss_weekly_member_tracking
  on public.world_boss_participants;
create trigger world_boss_weekly_member_tracking
  after insert
  on public.world_boss_participants
  for each row
  execute function public.track_world_boss_weekly_damage();

drop trigger if exists world_boss_weekly_damage_tracking
  on public.world_boss_participants;
create trigger world_boss_weekly_damage_tracking
  after update of total_damage
  on public.world_boss_participants
  for each row
  when (new.total_damage > old.total_damage)
  execute function public.track_world_boss_weekly_damage();
