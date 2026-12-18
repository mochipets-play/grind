create or replace function public.world_boss_week_start(at_time timestamptz)
returns date
language sql
stable
set search_path = ''
as $$
  select (
    date_trunc(
      'week',
      (at_time at time zone 'Asia/Manila') + interval '1 day'
    ) - interval '1 day'
  )::date;
$$;

revoke all on function public.world_boss_week_start(timestamptz)
  from public, anon, authenticated;

lock table public.world_boss_events, public.world_boss_participants, public.world_boss_fighters
  in access exclusive mode;

do $$
declare
  function_row record;
  updated_definition text;
  replacement_count integer := 0;
begin
  for function_row in
    select procedure.oid, pg_get_functiondef(procedure.oid) as definition
    from pg_proc as procedure
    join pg_namespace as namespace
      on namespace.oid = procedure.pronamespace
    where namespace.nspname = 'public'
      and procedure.prosrc like '%date_trunc(''week''%'
      and procedure.prosrc like '%at time zone ''UTC''%'
  loop
    updated_definition := replace(
      function_row.definition,
      'date_trunc(''week'', current_time_at at time zone ''UTC'')::date',
      'public.world_boss_week_start(current_time_at)'
    );
    updated_definition := replace(
      updated_definition,
      'date_trunc(''week'', clock_timestamp() at time zone ''UTC'')::date',
      'public.world_boss_week_start(clock_timestamp())'
    );
    updated_definition := replace(
      updated_definition,
      '(v_week_start::timestamp at time zone ''UTC'') + interval ''7 days''',
      '(v_week_start::timestamp at time zone ''Asia/Manila'') + interval ''7 days'''
    );

    if updated_definition <> function_row.definition then
      execute updated_definition;
      replacement_count := replacement_count + 1;
    end if;
  end loop;

  if replacement_count < 1 then
    raise exception 'Could not find World Boss functions using the UTC week boundary';
  end if;
end;
$$;

do $$
declare
  current_event public.world_boss_events%rowtype;
  current_philippines_week date := public.world_boss_week_start(clock_timestamp());
begin
  select *
  into current_event
  from public.world_boss_events
  where ends_at > clock_timestamp()
  order by week_start desc
  limit 1
  for update;

  if found and current_event.week_start <> current_philippines_week then
    if exists (
      select 1
      from public.world_boss_events
      where week_start = current_philippines_week
    ) then
      raise exception 'A World Boss already exists for the current Philippines week';
    end if;

    insert into public.world_boss_events (
      week_start,
      max_hp,
      current_hp,
      ends_at,
      defeated_at,
      rewards_distributed_at,
      next_attack_at,
      earthquake_triggered_at,
      normal_attack_enabled,
      normal_attack_interval_minutes,
      normal_attack_base_damage_percent,
      normal_attack_min_damage_percent,
      earthquake_enabled,
      earthquake_trigger_percent,
      earthquake_base_damage_percent,
      earthquake_min_damage_percent
    )
    values (
      current_philippines_week,
      current_event.max_hp,
      current_event.current_hp,
      (current_philippines_week::timestamp at time zone 'Asia/Manila') + interval '7 days',
      current_event.defeated_at,
      current_event.rewards_distributed_at,
      current_event.next_attack_at,
      current_event.earthquake_triggered_at,
      current_event.normal_attack_enabled,
      current_event.normal_attack_interval_minutes,
      current_event.normal_attack_base_damage_percent,
      current_event.normal_attack_min_damage_percent,
      current_event.earthquake_enabled,
      current_event.earthquake_trigger_percent,
      current_event.earthquake_base_damage_percent,
      current_event.earthquake_min_damage_percent
    );

    alter table public.world_boss_participants
      disable trigger world_boss_monthly_member_tracking;
    alter table public.world_boss_participants
      disable trigger world_boss_weekly_member_tracking;

    insert into public.world_boss_participants (
      week_start,
      profile_id,
      owned_pet_id,
      pet_name,
      pet_rarity,
      damage_per_hour,
      last_damage_at,
      total_damage,
      reward_points,
      boss_coin_awarded
    )
    select
      current_philippines_week,
      profile_id,
      owned_pet_id,
      pet_name,
      pet_rarity,
      damage_per_hour,
      last_damage_at,
      total_damage,
      reward_points,
      boss_coin_awarded
    from public.world_boss_participants
    where week_start = current_event.week_start;

    update public.world_boss_fighters
    set week_start = current_philippines_week
    where week_start = current_event.week_start;

    delete from public.world_boss_participants
    where week_start = current_event.week_start;

    delete from public.world_boss_events
    where week_start = current_event.week_start;

    alter table public.world_boss_participants
      enable trigger world_boss_monthly_member_tracking;
    alter table public.world_boss_participants
      enable trigger world_boss_weekly_member_tracking;
  end if;
end;
$$;
