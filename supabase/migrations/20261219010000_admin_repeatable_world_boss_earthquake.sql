create or replace function public.apply_world_boss_earthquake(
  p_week_start date,
  p_triggered_at timestamptz,
  p_force boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  boss_row public.world_boss_events%rowtype;
  fighter_row record;
  boss_damage integer;
  new_fighter_hp integer;
begin
  select *
  into boss_row
  from public.world_boss_events
  where week_start = p_week_start
  for update;

  if not found then
    raise exception 'Current World Boss could not be loaded';
  end if;
  if boss_row.earthquake_triggered_at is not null and not p_force then
    return;
  end if;
  if p_force and boss_row.defeated_at is not null then
    raise exception 'Cannot use Earthquake after the World Boss is defeated';
  end if;
  if p_force and not exists (
    select 1
    from public.world_boss_fighters
    where week_start = p_week_start
      and current_hp > 0
  ) then
    raise exception 'No living raid pet is available for Earthquake';
  end if;
  if not p_force and (
    not boss_row.earthquake_enabled
    or boss_row.current_hp::numeric
      > boss_row.max_hp::numeric * boss_row.earthquake_trigger_percent / 100
  ) then
    return;
  end if;

  update public.world_boss_events
  set earthquake_triggered_at = p_triggered_at
  where week_start = p_week_start;

  for fighter_row in
    select id, defense, max_hp, current_hp
    from public.world_boss_fighters
    where week_start = p_week_start
      and current_hp > 0
    order by id
    for update
  loop
    boss_damage := greatest(
      1,
      ceil(
        fighter_row.max_hp
          * greatest(
            boss_row.earthquake_min_damage_percent::numeric / 100,
            boss_row.earthquake_base_damage_percent::numeric / 100
              - fighter_row.defense::numeric / 100
          )
      )::integer
    );
    new_fighter_hp := greatest(0, fighter_row.current_hp - boss_damage);
    update public.world_boss_fighters
    set current_hp = new_fighter_hp,
        fainted_at = case
          when new_fighter_hp = 0 then p_triggered_at
          else null
        end
    where id = fighter_row.id;
  end loop;
end;
$$;

revoke all on function public.apply_world_boss_earthquake(date, timestamptz, boolean)
  from public, anon, authenticated;
grant execute on function public.apply_world_boss_earthquake(date, timestamptz, boolean)
  to service_role;
