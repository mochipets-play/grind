create table if not exists public.world_boss_monthly_scores (
  month_start date not null,
  profile_id uuid not null references public.profiles (id) on delete cascade,
  total_damage bigint not null default 0 check (total_damage >= 0),
  primary key (month_start, profile_id)
);

create index if not exists world_boss_monthly_scores_leaderboard_idx
  on public.world_boss_monthly_scores (month_start, total_damage desc);

alter table public.world_boss_monthly_scores enable row level security;
revoke all on public.world_boss_monthly_scores
  from public, anon, authenticated;

insert into public.world_boss_monthly_scores (
  month_start,
  profile_id,
  total_damage
)
select
  date_trunc('month', participant.week_start::timestamp)::date,
  participant.profile_id,
  sum(participant.total_damage)::bigint
from public.world_boss_participants as participant
join public.world_boss_events as event
  on event.week_start = participant.week_start
where event.ends_at > (
    date_trunc('month', clock_timestamp() at time zone 'UTC')
      at time zone 'UTC'
  )
  and participant.week_start < (
    date_trunc('month', clock_timestamp() at time zone 'UTC')
      + interval '1 month'
  )::date
group by date_trunc('month', participant.week_start::timestamp)::date,
         participant.profile_id
on conflict (month_start, profile_id) do update
set total_damage = excluded.total_damage;

create or replace function public.track_world_boss_monthly_damage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  damage_delta bigint;
  score_month date :=
    date_trunc('month', clock_timestamp() at time zone 'UTC')::date;
begin
  if tg_op = 'INSERT' then
    damage_delta := new.total_damage;
  else
    damage_delta := new.total_damage - old.total_damage;
  end if;

  if damage_delta > 0 then
    insert into public.world_boss_monthly_scores (
      month_start,
      profile_id,
      total_damage
    )
    values (score_month, new.profile_id, damage_delta)
    on conflict (month_start, profile_id) do update
    set total_damage =
      public.world_boss_monthly_scores.total_damage + excluded.total_damage;
  elsif tg_op = 'INSERT' then
    insert into public.world_boss_monthly_scores (
      month_start,
      profile_id,
      total_damage
    )
    values (score_month, new.profile_id, 0)
    on conflict (month_start, profile_id) do nothing;
  end if;

  return new;
end;
$$;

revoke all on function public.track_world_boss_monthly_damage()
  from public, anon, authenticated;

drop trigger if exists world_boss_monthly_member_tracking
  on public.world_boss_participants;
create trigger world_boss_monthly_member_tracking
  after insert
  on public.world_boss_participants
  for each row
  execute function public.track_world_boss_monthly_damage();

drop trigger if exists world_boss_monthly_damage_tracking
  on public.world_boss_participants;
create trigger world_boss_monthly_damage_tracking
  after update of total_damage
  on public.world_boss_participants
  for each row
  when (new.total_damage > old.total_damage)
  execute function public.track_world_boss_monthly_damage();
