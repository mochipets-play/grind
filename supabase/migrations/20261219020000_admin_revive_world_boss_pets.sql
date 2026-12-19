create or replace function public.admin_revive_world_boss_pets(
  p_admin_id uuid,
  p_profile_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  state_result jsonb;
  current_time_at timestamptz;
  v_week_start date;
  boss_row public.world_boss_events%rowtype;
  profile_role text;
  profile_status text;
  target_profile_status text;
  revived_count integer;
begin
  select role, status
  into profile_role, profile_status
  from public.profiles
  where id = p_admin_id;

  if not found or profile_role <> 'admin' or profile_status <> 'approved' then
    raise exception 'Approved administrator required';
  end if;

  if p_profile_id is not null then
    select status
    into target_profile_status
    from public.profiles
    where id = p_profile_id;

    if not found or target_profile_status <> 'approved' then
      raise exception 'Approved member required';
    end if;
  end if;

  state_result := public.world_boss_state(p_admin_id);
  v_week_start := (state_result ->> 'weekStartsAt')::date;
  current_time_at := clock_timestamp();

  select *
  into boss_row
  from public.world_boss_events
  where week_start = v_week_start
  for update;

  if not found then
    raise exception 'Current World Boss could not be loaded';
  end if;

  with revived as (
    update public.world_boss_fighters
    set current_hp = max_hp,
        is_fighting = boss_row.defeated_at is null,
        fainted_at = null,
        last_damage_at = current_time_at
    where week_start = v_week_start
      and current_hp = 0
      and (p_profile_id is null or profile_id = p_profile_id)
    returning id
  )
  select count(*)::integer
  into revived_count
  from revived;

  return jsonb_build_object(
    'weekStartsAt', v_week_start,
    'profileId', p_profile_id,
    'revivedCount', revived_count
  );
end;
$$;

revoke all on function public.admin_revive_world_boss_pets(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.admin_revive_world_boss_pets(uuid, uuid)
  to service_role;
