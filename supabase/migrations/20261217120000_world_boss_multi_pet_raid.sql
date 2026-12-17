drop index if exists public.world_boss_one_fighting_pet_per_member_idx;

update public.world_boss_fighters
set is_fighting = current_hp > 0;

do $$
declare
  function_definition text := pg_get_functiondef(
    'public.world_boss_state(uuid)'::regprocedure
  );
  old_available_guard text := $old$        and not exists (
          select 1
          from public.world_boss_fighters as living_fighter
          where living_fighter.week_start = v_week_start
            and living_fighter.profile_id = p_user_id
            and living_fighter.current_hp > 0
        )$old$;
  new_user_pet_fields text := $new$          'damage', fighter.total_damage,
          'fainted', fighter.current_hp = 0,
          'fighting', fighter.is_fighting$new$;
  old_user_pet_fields text := $old$          'damage', fighter.total_damage,
          'fainted', fighter.current_hp = 0$old$;
  old_available_pet_stats text := $old$          'attack', stats.attack,
          'defense', stats.defense,
          'maxHp', stats.max_hp$old$;
  new_available_pet_stats text := $new$          'attack', stats.attack + owned.attack_stat_points * 10
            + case when owned.attack_juice_until > current_time_at then 100 else 0 end,
          'defense', stats.defense + owned.defense_stat_points
            + case when owned.defense_juice_until > current_time_at then 100 else 0 end,
          'maxHp', stats.max_hp + owned.hp_stat_points * 10
            + case when owned.hp_juice_until > current_time_at then 300 else 0 end$new$;
begin
  if position(old_available_guard in function_definition) = 0 then
    raise exception 'Could not locate World Boss single-fighter availability guard';
  end if;
  function_definition := replace(function_definition, old_available_guard, '');

  if position(old_user_pet_fields in function_definition) = 0 then
    raise exception 'Could not locate World Boss fighter status fields';
  end if;
  function_definition := replace(function_definition, old_user_pet_fields, new_user_pet_fields);

  if position(old_available_pet_stats in function_definition) = 0 then
    raise exception 'Could not locate World Boss available pet combat stats';
  end if;
  function_definition := replace(
    function_definition,
    old_available_pet_stats,
    new_available_pet_stats
  );
  execute function_definition;
end;
$$;

create or replace function public.accrue_world_boss_pet_damage(
  p_week_start date,
  p_until timestamptz
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  remaining_hp bigint;
  original_hp bigint;
  fighter_row record;
  allocation_row record;
  base_attack integer;
  boosted_seconds numeric;
  boosted_damage numeric;
  base_damage numeric;
  exact_damage numeric;
  damage_to_add bigint;
  actual_damage bigint;
  damage_seconds numeric;
  total_damage_requested numeric := 0;
  unallocated_damage bigint := 0;
  allocation_rank integer := 0;
  damage_rows jsonb := '[]'::jsonb;
begin
  select current_hp
  into remaining_hp
  from public.world_boss_events
  where week_start = p_week_start
  for update;

  if not found then
    raise exception 'Current World Boss could not be loaded';
  end if;
  if remaining_hp <= 0 then
    return 0;
  end if;
  original_hp := remaining_hp;

  for fighter_row in
    select id, profile_id, owned_pet_id, attack, last_damage_at,
           attack_juice_until, defense_juice_until, hp_juice_until,
           defense, max_hp, current_hp
    from public.world_boss_fighters
    where week_start = p_week_start
      and is_fighting
      and current_hp > 0
      and last_damage_at < p_until
    order by profile_id, id
    for update
  loop
    base_attack := greatest(
      1,
      fighter_row.attack - case
        when fighter_row.attack_juice_until is not null then 100
        else 0
      end
    );
    boosted_seconds := greatest(
      0,
      extract(
        epoch from (
          least(p_until, coalesce(fighter_row.attack_juice_until, fighter_row.last_damage_at))
          - fighter_row.last_damage_at
        )
      )
    );
    boosted_damage := boosted_seconds * (base_attack + 100)::numeric / 3600;
    base_damage := greatest(
      0,
      extract(
        epoch from (
          p_until - greatest(
            fighter_row.last_damage_at,
            coalesce(fighter_row.attack_juice_until, fighter_row.last_damage_at)
          )
        )
      )
    ) * base_attack::numeric / 3600;
    exact_damage := boosted_damage + base_damage;
    damage_to_add := floor(exact_damage)::bigint;
    if damage_to_add <= 0 then
      continue;
    end if;

    total_damage_requested := total_damage_requested + damage_to_add;
    damage_rows := damage_rows || jsonb_build_array(jsonb_build_object(
      'id', fighter_row.id,
      'profile_id', fighter_row.profile_id,
      'owned_pet_id', fighter_row.owned_pet_id,
      'attack', fighter_row.attack,
      'last_damage_at', fighter_row.last_damage_at,
      'attack_juice_until', fighter_row.attack_juice_until,
      'defense_juice_until', fighter_row.defense_juice_until,
      'hp_juice_until', fighter_row.hp_juice_until,
      'defense', fighter_row.defense,
      'max_hp', fighter_row.max_hp,
      'current_hp', fighter_row.current_hp,
      'base_attack', base_attack,
      'boosted_seconds', boosted_seconds,
      'boosted_damage', boosted_damage,
      'damage_to_add', damage_to_add
    ));
  end loop;

  if total_damage_requested > original_hp then
    select original_hp - coalesce(
      sum(floor(original_hp::numeric * candidate.damage_to_add / total_damage_requested)::bigint),
      0
    )
    into unallocated_damage
    from jsonb_to_recordset(damage_rows) as candidate(
      damage_to_add bigint
    );
  end if;

  for allocation_row in
    select *
    from jsonb_to_recordset(damage_rows) as candidate(
      id uuid,
      profile_id uuid,
      owned_pet_id uuid,
      attack integer,
      last_damage_at timestamptz,
      attack_juice_until timestamptz,
      defense_juice_until timestamptz,
      hp_juice_until timestamptz,
      defense integer,
      max_hp integer,
      current_hp integer,
      base_attack integer,
      boosted_seconds numeric,
      boosted_damage numeric,
      damage_to_add bigint
    )
    order by
      case
        when total_damage_requested > original_hp then
          original_hp::numeric * candidate.damage_to_add / total_damage_requested
            - floor(original_hp::numeric * candidate.damage_to_add / total_damage_requested)
        else 0
      end desc,
      candidate.profile_id,
      candidate.id
  loop
    allocation_rank := allocation_rank + 1;
    actual_damage := case
      when total_damage_requested <= original_hp then allocation_row.damage_to_add
      else floor(
        original_hp::numeric * allocation_row.damage_to_add / total_damage_requested
      )::bigint
    end;
    if total_damage_requested > original_hp and allocation_rank <= unallocated_damage then
      actual_damage := actual_damage + 1;
    end if;
    remaining_hp := remaining_hp - actual_damage;

    if actual_damage < allocation_row.damage_to_add then
      damage_seconds := extract(epoch from (p_until - allocation_row.last_damage_at));
    elsif actual_damage::numeric <= allocation_row.boosted_damage then
      damage_seconds := actual_damage::numeric * 3600
        / (allocation_row.base_attack + 100);
    else
      damage_seconds := allocation_row.boosted_seconds
        + (actual_damage::numeric - allocation_row.boosted_damage)
          * 3600 / allocation_row.base_attack;
    end if;

    update public.world_boss_fighters
    set total_damage = total_damage + actual_damage,
        last_damage_at = allocation_row.last_damage_at
          + make_interval(secs => damage_seconds::double precision),
        attack = case
          when attack_juice_until is not null and attack_juice_until <= p_until
            then greatest(1, attack - 100)
          else attack
        end,
        defense = case
          when defense_juice_until is not null and defense_juice_until <= p_until
            then greatest(0, defense - 100)
          else defense
        end,
        max_hp = case
          when hp_juice_until is not null and hp_juice_until <= p_until
            then greatest(1, max_hp - 300)
          else max_hp
        end,
        current_hp = case
          when hp_juice_until is not null and hp_juice_until <= p_until
            then least(current_hp, greatest(1, max_hp - 300))
          else current_hp
        end,
        attack_juice_until = case
          when attack_juice_until <= p_until then null
          else attack_juice_until
        end,
        defense_juice_until = case
          when defense_juice_until <= p_until then null
          else defense_juice_until
        end,
        hp_juice_until = case
          when hp_juice_until <= p_until then null
          else hp_juice_until
        end
    where id = allocation_row.id;

    update public.world_boss_participants
    set total_damage = total_damage + actual_damage
    where week_start = p_week_start
      and profile_id = allocation_row.profile_id;
  end loop;

  update public.world_boss_fighters
  set attack = case
        when attack_juice_until is not null and attack_juice_until <= p_until
          then greatest(1, attack - 100)
        else attack
      end,
      defense = case
        when defense_juice_until is not null and defense_juice_until <= p_until
          then greatest(0, defense - 100)
        else defense
      end,
      current_hp = case
        when hp_juice_until is not null and hp_juice_until <= p_until
          then least(current_hp, greatest(1, max_hp - 300))
        else current_hp
      end,
      max_hp = case
        when hp_juice_until is not null and hp_juice_until <= p_until
          then greatest(1, max_hp - 300)
        else max_hp
      end,
      attack_juice_until = case
        when attack_juice_until <= p_until then null
        else attack_juice_until
      end,
      defense_juice_until = case
        when defense_juice_until <= p_until then null
        else defense_juice_until
      end,
      hp_juice_until = case
        when hp_juice_until <= p_until then null
        else hp_juice_until
      end
  where week_start = p_week_start
    and (
      attack_juice_until <= p_until
      or defense_juice_until <= p_until
      or hp_juice_until <= p_until
    );

  update public.world_boss_participants as participant
  set damage_per_hour = fighter.attack
  from public.world_boss_fighters as fighter
  where fighter.week_start = p_week_start
    and participant.week_start = p_week_start
    and participant.profile_id = fighter.profile_id
    and participant.owned_pet_id = fighter.owned_pet_id
    and fighter.attack_juice_until is null;

  update public.world_boss_events
  set current_hp = remaining_hp,
      defeated_at = case
        when remaining_hp = 0 then p_until
        else defeated_at
      end
  where week_start = p_week_start;

  return remaining_hp;
end;
$$;

revoke all on function public.accrue_world_boss_pet_damage(date, timestamptz)
  from public, anon, authenticated;
grant execute on function public.accrue_world_boss_pet_damage(date, timestamptz)
  to service_role;

create or replace function public.join_world_boss_pets(
  p_user_id uuid,
  p_owned_pet_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  state_result jsonb;
  v_week_start date;
  boss_row public.world_boss_events%rowtype;
  pet_row record;
  stats record;
  combat_attack integer;
  combat_defense integer;
  combat_max_hp integer;
  current_time_at timestamptz := clock_timestamp();
  selected_count integer;
  valid_count integer;
  joined_count integer := 0;
begin
  if p_owned_pet_ids is null or cardinality(p_owned_pet_ids) not between 1 and 6 then
    raise exception 'Choose between 1 and 6 active pets for the World Boss';
  end if;

  select count(distinct selected.pet_id)::integer
  into selected_count
  from unnest(p_owned_pet_ids) as selected(pet_id);
  if selected_count <> cardinality(p_owned_pet_ids) then
    raise exception 'Choose each active pet only once';
  end if;

  state_result := public.world_boss_state(p_user_id);
  v_week_start := (state_result ->> 'weekStartsAt')::date;

  select *
  into boss_row
  from public.world_boss_events
  where week_start = v_week_start
  for update;

  if boss_row.defeated_at is not null then
    raise exception 'The World Boss has already been defeated';
  end if;

  select count(*)::integer
  into valid_count
  from public.owned_pets as owned
  where owned.id = any(p_owned_pet_ids)
    and owned.profile_id = p_user_id
    and owned.is_active
    and not exists (
      select 1
      from public.world_boss_fighters as existing_fighter
      where existing_fighter.week_start = v_week_start
        and existing_fighter.profile_id = p_user_id
        and existing_fighter.owned_pet_id = owned.id
    );

  if valid_count <> cardinality(p_owned_pet_ids) then
    raise exception 'Choose active pets that have not joined this week''s raid';
  end if;

  for pet_row in
    select
      owned.id,
      catalog.name,
      owned.rarity,
      owned.level,
      owned.points_per_hour,
      owned.attack_stat_points,
      owned.defense_stat_points,
      owned.hp_stat_points,
      owned.attack_juice_until,
      owned.defense_juice_until,
      owned.hp_juice_until
    from public.owned_pets as owned
    join public.pet_catalog as catalog on catalog.id = owned.pet_id
    where owned.id = any(p_owned_pet_ids)
      and owned.profile_id = p_user_id
      and owned.is_active
    order by owned.id
    for update of owned
  loop
    joined_count := joined_count + 1;
    select *
    into stats
    from public.world_boss_pet_combat_stats(
      pet_row.rarity,
      pet_row.points_per_hour,
      pet_row.level
    );
    combat_attack := stats.attack + pet_row.attack_stat_points * 10
      + case when pet_row.attack_juice_until > current_time_at then 100 else 0 end;
    combat_defense := stats.defense + pet_row.defense_stat_points
      + case when pet_row.defense_juice_until > current_time_at then 100 else 0 end;
    combat_max_hp := stats.max_hp + pet_row.hp_stat_points * 10
      + case when pet_row.hp_juice_until > current_time_at then 300 else 0 end;

    insert into public.world_boss_participants (
      week_start,
      profile_id,
      owned_pet_id,
      pet_name,
      pet_rarity,
      damage_per_hour,
      last_damage_at
    )
    values (
      v_week_start,
      p_user_id,
      pet_row.id,
      pet_row.name,
      pet_row.rarity,
      combat_attack,
      current_time_at
    )
    on conflict (week_start, profile_id) do nothing;

    insert into public.world_boss_fighters (
      week_start,
      profile_id,
      owned_pet_id,
      pet_name,
      pet_rarity,
      attack,
      defense,
      max_hp,
      current_hp,
      is_fighting,
      last_damage_at,
      attack_juice_until,
      defense_juice_until,
      hp_juice_until
    )
    values (
      v_week_start,
      p_user_id,
      pet_row.id,
      pet_row.name,
      pet_row.rarity,
      combat_attack,
      combat_defense,
      combat_max_hp,
      combat_max_hp,
      true,
      current_time_at,
      case when pet_row.attack_juice_until > current_time_at
        then pet_row.attack_juice_until end,
      case when pet_row.defense_juice_until > current_time_at
        then pet_row.defense_juice_until end,
      case when pet_row.hp_juice_until > current_time_at
        then pet_row.hp_juice_until end
    );
  end loop;

  if joined_count <> cardinality(p_owned_pet_ids) then
    raise exception 'Choose active pets that have not joined this week''s raid';
  end if;

  return public.world_boss_state(p_user_id);
end;
$$;

revoke all on function public.join_world_boss_pets(uuid, uuid[])
  from public, anon, authenticated;
grant execute on function public.join_world_boss_pets(uuid, uuid[])
  to service_role;

create or replace function public.join_world_boss(
  p_user_id uuid,
  p_owned_pet_id uuid
)
returns jsonb
language sql
security definer
set search_path = ''
as $$
  select public.join_world_boss_pets(p_user_id, array[p_owned_pet_id]);
$$;

revoke all on function public.join_world_boss(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.join_world_boss(uuid, uuid)
  to service_role;

create or replace function public.use_world_boss_revive_pill(
  p_user_id uuid,
  p_owned_pet_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  state_result jsonb;
  v_week_start date;
  boss_row public.world_boss_events%rowtype;
  fighter_row public.world_boss_fighters%rowtype;
  revive_pill_quantity integer;
  current_time_at timestamptz := clock_timestamp();
begin
  state_result := public.world_boss_state(p_user_id);
  v_week_start := (state_result ->> 'weekStartsAt')::date;

  select *
  into boss_row
  from public.world_boss_events
  where week_start = v_week_start
  for update;

  if boss_row.defeated_at is not null then
    raise exception 'The World Boss raid has ended';
  end if;

  select *
  into fighter_row
  from public.world_boss_fighters
  where week_start = v_week_start
    and profile_id = p_user_id
    and owned_pet_id = p_owned_pet_id
  for update;

  if not found then
    raise exception 'This pet has not joined the current World Boss raid';
  end if;
  if fighter_row.current_hp > 0 then
    raise exception 'This pet has not fainted';
  end if;

  select quantity
  into revive_pill_quantity
  from public.inventory_items
  where profile_id = p_user_id
    and item_type = 'revive_pill'
  for update;
  if not found or revive_pill_quantity < 1 then
    raise exception 'You need a Revive Pill to revive this pet';
  end if;

  perform public.accrue_active_pet_points(p_user_id);
  perform public.consume_game_inventory_item(p_user_id, 'revive_pill', 1);

  update public.owned_pets
  set last_points_accrual_at = current_time_at
  where id = p_owned_pet_id
    and profile_id = p_user_id;

  update public.world_boss_fighters
  set current_hp = max_hp,
      is_fighting = true,
      fainted_at = null,
      last_damage_at = current_time_at
  where id = fighter_row.id;

  return public.world_boss_state(p_user_id);
end;
$$;

revoke all on function public.use_world_boss_revive_pill(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.use_world_boss_revive_pill(uuid, uuid)
  to service_role;
