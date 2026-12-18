do $$
declare
  function_definition text;
  coin_roll_pattern text := 'v_boss_coin_awarded[[:space:]]*:=[^;]*;';
  guaranteed_coin_award text := 'v_boss_coin_awarded := true;';
  coin_roll_count integer;
begin
  select pg_get_functiondef('public.world_boss_state(uuid)'::regprocedure)
  into function_definition;

  if function_definition is null then
    raise exception 'World Boss state function could not be loaded';
  end if;

  select count(*)
  into coin_roll_count
  from regexp_matches(function_definition, coin_roll_pattern, 'g');

  if coin_roll_count <> 1 then
    raise exception 'Expected one World Boss top-three coin roll, found %', coin_roll_count;
  end if;

  function_definition := regexp_replace(
    function_definition,
    coin_roll_pattern,
    guaranteed_coin_award,
    'g'
  );
  execute function_definition;
end;
$$;

create or replace function public.award_world_boss_participant_rewards()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  participant_row record;
  current_balance integer;
begin
  if old.rewards_distributed_at is not null
     or new.rewards_distributed_at is null then
    return new;
  end if;

  for participant_row in
    select ranked.profile_id, ranked.rank
    from (
      select
        profile_id,
        row_number() over (
          order by total_damage desc, profile_id
        )::integer as rank
      from public.world_boss_participants
      where week_start = new.week_start
    ) as ranked
    where ranked.rank = 1 or ranked.rank >= 4
    order by ranked.rank
  loop
    if participant_row.rank = 1 then
      perform public.add_game_inventory_item(
        participant_row.profile_id,
        'syringe_sss',
        'Syringe (SSS)',
        'Instantly hatch a Common Egg into a random Godly pet.',
        1
      );
      continue;
    end if;

    update public.profiles
    set points_balance = points_balance + 50
    where id = participant_row.profile_id
      and points_balance <= 2147483597
    returning points_balance into current_balance;

    if not found then
      select points_balance
      into current_balance
      from public.profiles
      where id = participant_row.profile_id;

      if found then
        raise exception 'MochiPoint balance limit reached; World Boss rewards could not be distributed';
      end if;
      continue;
    end if;

    insert into public.point_transactions (profile_id, amount, note)
    values (
      participant_row.profile_id,
      50,
      'World Boss rank #' || participant_row.rank::text || ' reward'
    );

    update public.world_boss_participants
    set reward_points = 50
    where week_start = new.week_start
      and profile_id = participant_row.profile_id;

    if random() < 0.01 then
      perform public.add_game_inventory_item(
        participant_row.profile_id,
        'mochi_boss_coin',
        'Mochi Boss Coin',
        'A rare coin awarded for defeating the weekly World Boss. More uses coming soon!',
        1
      );

      update public.world_boss_participants
      set boss_coin_awarded = true
      where week_start = new.week_start
        and profile_id = participant_row.profile_id;
    end if;
  end loop;

  return new;
end;
$$;

revoke all on function public.award_world_boss_participant_rewards()
  from public, anon, authenticated;
